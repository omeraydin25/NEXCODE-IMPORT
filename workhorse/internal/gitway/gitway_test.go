package gitway

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/stretchr/testify/require"

	"gitlab.com/gitlab-org/labkit/correlation"

	"gitlab.com/gitlab-org/gitlab/workhorse/internal/helper"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/helper/nginx"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/urlprefix"
)

type gitwayRequest struct {
	requestURI string
	host       string
	header     http.Header
}

// startGitway starts a fake gitway that records each request and answers
// with reply.
func startGitway(t *testing.T, reply http.HandlerFunc) (*httptest.Server, chan gitwayRequest) {
	t.Helper()

	// Buffered so an unexpected request fails the test's assertion instead
	// of blocking the fake.
	requests := make(chan gitwayRequest, 4)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests <- gitwayRequest{requestURI: r.RequestURI, host: r.Host, header: r.Header.Clone()}
		reply(w, r)
	}))
	t.Cleanup(server.Close)

	return server, requests
}

func answerOK(http.ResponseWriter, *http.Request) {}

// serve runs r through a handler proxying to gitwayServer. The recorder starts
// with NGINX buffering off, as upstream.ServeHTTP does for every request.
func serve(t *testing.T, gitwayServer *httptest.Server, prefix urlprefix.Prefix, r *http.Request) *httptest.ResponseRecorder {
	t.Helper()

	handler := NewHandler(helper.URLMustParse(gitwayServer.URL), prefix, "test-version", http.DefaultTransport)
	w := httptest.NewRecorder()
	nginx.DisableResponseBuffering(w)
	handler.ServeHTTP(w, r)

	return w
}

func TestGitwayPath(t *testing.T) {
	tests := []struct {
		desc       string
		publicPath string
		want       string // "" when the path isn't gitway's
	}{
		{
			desc:       "bare git ref advertisement",
			publicPath: "/api/repository.git/info/refs",
			want:       "/v1/repository.git/info/refs",
		},
		{
			desc:       "bare git upload-pack",
			publicPath: "/api/repository.git/git-upload-pack",
			want:       "/v1/repository.git/git-upload-pack",
		},
		{
			desc:       "git named by UUID",
			publicPath: "/api/repository/0f8fad5b-d9cb-469f-a165-70867728950e.git/info/refs",
			want:       "/v1/repository/0f8fad5b-d9cb-469f-a165-70867728950e.git/info/refs",
		},
		{
			desc:       "git named by group, subgroup and project",
			publicPath: "/api/repository/group/subgroup/project.git/git-upload-pack",
			want:       "/v1/repository/group/subgroup/project.git/git-upload-pack",
		},
		{
			desc:       "git push named by project",
			publicPath: "/api/repository/group/project.git/git-receive-pack",
			want:       "/v1/repository/group/project.git/git-receive-pack",
		},
		{
			desc:       "git named by an encoded project path",
			publicPath: "/api/repository/group%2Fproject.git/info/refs",
			want:       "/v1/repository/group%2Fproject.git/info/refs",
		},
		{
			desc:       "files",
			publicPath: "/api/repository/files",
			want:       "/v1/files",
		},
		{
			desc:       "commits",
			publicPath: "/api/repository/commits",
			want:       "/v1/commits",
		},
		{
			desc:       "encoded slashes kept",
			publicPath: "/api/repository/files/a%2Fb/raw",
			want:       "/v1/files/a%2Fb/raw",
		},
		{
			// Only a smart HTTP endpoint after the .git segment makes a path git.
			desc:       "a .git segment in an operation",
			publicPath: "/api/repository/files/foo.git/raw",
			want:       "/v1/files/foo.git/raw",
		},
		{
			desc:       "a smart HTTP endpoint after a segment not ending in .git",
			publicPath: "/api/repository/foo.gitx/info/refs",
			want:       "/v1/foo.gitx/info/refs",
		},
		{
			desc:       "a smart HTTP endpoint with more after it",
			publicPath: "/api/repository/project.git/info/refs/more",
			want:       "/v1/project.git/info/refs/more",
		},
		{
			desc:       "bare /api/repository",
			publicPath: "/api/repository",
		},
		{
			desc:       "bare /api/repository.git",
			publicPath: "/api/repository.git",
		},
		{
			desc:       "a longer name",
			publicPath: "/api/repositoryfoo/files",
		},
		{
			desc:       "another API",
			publicPath: "/api/v4/projects/1",
		},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			got, ok := gitwayPath(tc.publicPath)

			require.Equal(t, tc.want != "", ok)
			require.Equal(t, tc.want, got)
		})
	}
}

func TestNewHandlerRewritesThePath(t *testing.T) {
	tests := []struct {
		desc    string
		prefix  urlprefix.Prefix
		target  string
		wantURI string
	}{
		{
			desc:    "query kept as sent",
			target:  "/api/repository/files?ref=main&path=a%2Fb.txt&path=c+d",
			wantURI: "/v1/files?ref=main&path=a%2Fb.txt&path=c+d",
		},
		{
			desc:    "a bare clone",
			target:  "/api/repository.git/info/refs?service=git-upload-pack",
			wantURI: "/v1/repository.git/info/refs?service=git-upload-pack",
		},
		{
			desc:    "a named clone",
			target:  "/api/repository/group/project.git/git-upload-pack",
			wantURI: "/v1/repository/group/project.git/git-upload-pack",
		},
		{
			desc:    "a .git only in the query",
			target:  "/api/repository/files?path=project.git/info/refs",
			wantURI: "/v1/files?path=project.git/info/refs",
		},
		{
			// upstream.configureURLPrefix always ends the prefix with a slash.
			desc:    "relative URL root stripped",
			prefix:  "/gitlab/",
			target:  "/gitlab/api/repository/files?path=a",
			wantURI: "/v1/files?path=a",
		},
		{
			desc:    "dot segments resolved as routing does",
			target:  "/api/v4/../repository/files?path=a",
			wantURI: "/v1/files?path=a",
		},
		{
			desc:    "escapes kept",
			target:  "/api/repository/files/a%2Fb/raw",
			wantURI: "/v1/files/a%2Fb/raw",
		},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			gitwayServer, requests := startGitway(t, answerOK)

			w := serve(t, gitwayServer, tc.prefix, httptest.NewRequest(http.MethodGet, tc.target, nil))

			require.Equal(t, http.StatusOK, w.Code)
			require.Equal(t, tc.wantURI, (<-requests).requestURI)
		})
	}
}

func TestNewHandlerRefusesAPathThatLeavesTheRepositoryAPI(t *testing.T) {
	tests := []struct {
		desc       string
		target     string
		wantStatus int
	}{
		{
			// Routing never sends this one here: it cleans to
			// /api/v4/projects/1, which RoutePattern doesn't match.
			desc:       "dot segments",
			target:     "/api/repository/../v4/projects/1",
			wantStatus: http.StatusNotFound,
		},
		{
			desc:       "a path RoutePattern doesn't match",
			target:     "/api/repositoryfoo/files",
			wantStatus: http.StatusNotFound,
		},
		{
			desc:       "escaped dot segments",
			target:     "/api/repository/%2e%2e/%2E%2E/metrics",
			wantStatus: http.StatusBadRequest,
		},
		{
			desc:       "an escaped dot segment after a slash",
			target:     "/api/repository/files%2F..",
			wantStatus: http.StatusBadRequest,
		},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			gitwayServer, requests := startGitway(t, answerOK)

			w := serve(t, gitwayServer, "", httptest.NewRequest(http.MethodGet, tc.target, nil))

			require.Equal(t, tc.wantStatus, w.Code)
			require.Empty(t, requests)
		})
	}
}

func TestNewHandlerForwardsAuthAndClientHeaders(t *testing.T) {
	gitwayServer, requests := startGitway(t, answerOK)

	r := httptest.NewRequest(http.MethodGet, "http://gitlab.example.com/api/repository/files?path=a", nil)
	r.Header.Set("Authorization", "Bearer token")
	r.RemoteAddr = "203.0.113.7:51234"
	r = r.WithContext(correlation.ContextWithCorrelation(r.Context(), "the-correlation-id"))

	serve(t, gitwayServer, "", r)

	got := <-requests
	require.Equal(t, "Bearer token", got.header.Get("Authorization"))
	require.Equal(t, "the-correlation-id", got.header.Get("X-Request-ID"))
	require.True(t, strings.HasSuffix(got.header.Get("X-Forwarded-For"), "203.0.113.7"), got.header.Get("X-Forwarded-For"))
	require.Equal(t, helper.URLMustParse(gitwayServer.URL).Host, got.host, "a host-routing hop in front of gitway sees gitway's host")
	require.Equal(t, "gitlab.example.com", got.header.Get("X-Forwarded-Host"))
}

func TestNewHandlerReturnsGitwayErrorsUnchanged(t *testing.T) {
	const body = `{"error":"invalid_token","error_description":"the token has expired"}`

	gitwayServer, _ := startGitway(t, func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("WWW-Authenticate", `Bearer error="invalid_token"`)
		w.WriteHeader(http.StatusUnauthorized)
		_, _ = io.WriteString(w, body)
	})

	w := serve(t, gitwayServer, "", httptest.NewRequest(http.MethodGet, "/api/repository/files?path=a", nil))

	require.Equal(t, http.StatusUnauthorized, w.Code)
	require.JSONEq(t, body, w.Body.String())
	require.Equal(t, `Bearer error="invalid_token"`, w.Header().Get("WWW-Authenticate"))
}

func TestNewHandlerKeepsNGINXBufferingOff(t *testing.T) {
	gitwayServer, _ := startGitway(t, answerOK)

	w := serve(t, gitwayServer, "", httptest.NewRequest(http.MethodGet, "/api/repository/files?path=a", nil))

	require.Equal(t, "no", w.Header().Get(nginx.ResponseBufferHeader))
}

// TestNewHandlerStreamsTheResponse pins that the start of gitway's response
// reaches the client before gitway has finished, which the reverse proxy does
// for a response of unknown length and a buffering change would break.
func TestNewHandlerStreamsTheResponse(t *testing.T) {
	firstSent := make(chan struct{})
	finish := make(chan struct{})
	finishOnce := sync.OnceFunc(func() { close(finish) })

	gitwayServer, _ := startGitway(t, func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, "[first")
		w.(http.Flusher).Flush()
		close(firstSent)

		select {
		case <-finish:
		case <-r.Context().Done():
			return
		}

		_, _ = io.WriteString(w, ",second]")
	})

	handler := NewHandler(helper.URLMustParse(gitwayServer.URL), "", "test-version", http.DefaultTransport)
	workhorse := httptest.NewServer(handler)
	t.Cleanup(workhorse.Close)
	// Registered last so it runs first: a failure before finishOnce below
	// would otherwise leave gitway's handler waiting while the servers close.
	t.Cleanup(finishOnce)

	resp, err := http.Get(workhorse.URL + "/api/repository/files?path=a") //nolint:bodyclose // closed by the defer below; the linter loses it in the goroutine
	require.NoError(t, err)
	defer resp.Body.Close()

	<-firstSent

	first := make(chan string, 1)
	go func() {
		buf := make([]byte, len("[first"))
		_, _ = io.ReadFull(resp.Body, buf)
		first <- string(buf)
	}()

	select {
	case got := <-first:
		require.Equal(t, "[first", got)
	case <-time.After(5 * time.Second):
		t.Fatal("the first chunk didn't arrive before gitway finished")
	}

	finishOnce()

	rest, err := io.ReadAll(resp.Body)
	require.NoError(t, err)
	require.Equal(t, ",second]", string(rest))
}
