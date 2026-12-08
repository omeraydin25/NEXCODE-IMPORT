// Package gitway proxies the repository API under /api/repository to gitway,
// which serves it without Rails.
//
// A client holding a gitlab-repositories token, minted by Rails through
// POST /api/v4/token_exchange, calls /api/repository/... on the GitLab host,
// and clones from /api/repository.git. The token names its repository, so
// neither path has to. Workhorse proxies the request to gitway's HTTP listener
// without asking Rails first: gitway checks the token, finds the repository it
// names and answers from Gitaly. See gitway's ADR-005:
// https://gitlab.com/gitlab-org/gitway/-/blob/main/docs/adr/005_serve_repository_reads_over_rest_with_rails_issued_tokens.md
//
// gitway serves the same API under its own paths, so Workhorse rewrites the
// path on the way (see gitwayPath):
//
//	/api/repository.git/info/refs               -> /v1/repository.git/info/refs
//	/api/repository/group/project.git/info/refs -> /v1/repository/group/project.git/info/refs
//	/api/repository/files                       -> /v1/files
package gitway

import (
	"net/http"
	"net/url"
	"regexp"
	"strings"

	"gitlab.com/gitlab-org/gitlab/workhorse/internal/proxy"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/urlprefix"
)

// RoutePattern selects the requests Workhorse sends to gitway: the operations
// under /api/repository/, such as /api/repository/files, and git over HTTP
// under /api/repository.git/. Routing matches it against the cleaned path with
// the relative URL root stripped.
//
// No Rails route is mounted there, and every path under /api/ is reserved, so
// no group, user or project can take it either.
const RoutePattern = `^/api/repository(?:/|\.git/)`

const (
	publicPrefix    = "/api/repository/"
	publicGitPrefix = "/api/repository.git/"
)

// namedGitRegexp matches the rest of a path under /api/repository/ that names
// its repository for git over HTTP, such as group/project.git/info/refs: a
// segment ending in .git followed by one of the smart HTTP endpoints.
var namedGitRegexp = regexp.MustCompile(`\A(?:[^/]+/)*[^/]+\.git/(?:info/refs|git-upload-pack|git-receive-pack)\z`)

// gitwayPath maps the escaped path of a request routing sent here to the path
// gitway serves it at:
//
//  1. /api/repository.git/<rest> goes to /v1/repository.git/<rest>.
//  2. /api/repository/<name>.git/<endpoint>, where <endpoint> is info/refs,
//     git-upload-pack or git-receive-pack, goes to
//     /v1/repository/<name>.git/<endpoint>.
//  3. /api/repository/<operation> goes to /v1/<operation>.
//
// It reports false for a path outside /api/repository/ and
// /api/repository.git/.
func gitwayPath(publicPath string) (string, bool) {
	if rest, ok := strings.CutPrefix(publicPath, publicGitPrefix); ok {
		return "/v1/repository.git/" + rest, true
	}

	rest, ok := strings.CutPrefix(publicPath, publicPrefix)
	if !ok {
		return "", false
	}

	if namedGitRegexp.MatchString(rest) {
		return "/v1/repository/" + rest, true
	}

	return "/v1/" + rest, true
}

// NewHandler proxies a request that matches RoutePattern to gitway at backend,
// at the path gitwayPath maps it to. The query goes to gitway as sent.
//
// Apart from the path and the Host header, which names gitway, the request
// reaches gitway as the client sent it, except that Workhorse sets its usual
// proxy headers, replacing any the client sent. Its Authorization header
// carries the token gitway checks, and nothing Workhorse signs for Rails goes
// with it.
//
// X-Request-ID carries the correlation ID. The last X-Forwarded-For entry is
// the address Workhorse resolved for the client: the leftmost public address
// in the incoming X-Forwarded-For, from any peer, or else the peer's own.
// trusted_cidrs_for_x_forwarded_for doesn't apply, so the entry is only as
// reliable as the proxy in front of Workhorse that sets X-Forwarded-For.
//
// gitway's response is never handed to send-data, sendfile or the error
// pages, so its JSON errors reach the client unchanged and its headers can't
// make Workhorse fetch or serve anything on its behalf.
func NewHandler(backend *url.URL, prefix urlprefix.Prefix, version string, rt http.RoundTripper) http.Handler {
	p := proxy.NewProxy(backend, version, rt, proxy.WithCorrelationID(), proxy.WithForcedTargetHostHeader())
	// upstream.ServeHTTP turns NGINX's response buffering off for every
	// request, and the proxy would turn it back on. Keep it off: gitway
	// streams as Gitaly answers, so a client that reads slowly should slow
	// gitway down, not fill NGINX's buffers.
	p.AllowResponseBuffering = false

	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Map the path routing matched, which can differ from the raw one:
		// /api/v4/../repository/files was routed here, but its raw form doesn't
		// start with /api/repository/.
		rawPath, ok := gitwayPath(prefix.CleanedPath(r.URL.EscapedPath()))
		if !ok {
			// Unreachable through routing, which matched RoutePattern against
			// this same path. It guards a handler mounted anywhere else.
			http.NotFound(w, r)
			return
		}

		// Cleaning the escaped path can't see %2e or %2F, so the unescaped
		// path can still hold ., .. or empty segments that would move it
		// somewhere else on gitway. Refuse any path cleaning would change.
		// EscapedPath is always validly escaped, so the err check is only
		// defensive.
		path, err := url.PathUnescape(rawPath)
		if err != nil || urlprefix.CleanURIPath(path) != path {
			http.Error(w, "Bad Request", http.StatusBadRequest)
			return
		}

		target := *r.URL
		target.Path = path
		target.RawPath = rawPath

		// A shallow copy is enough: the reverse proxy clones the request
		// before changing it.
		out := r.WithContext(r.Context())
		out.URL = &target
		out.RequestURI = ""

		p.ServeHTTP(w, out)
	})
}
