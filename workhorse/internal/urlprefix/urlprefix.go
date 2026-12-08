// Package urlprefix provides functionality for handling URL prefixes.
package urlprefix

import (
	"path"
	"strings"
)

// Prefix represents a URL prefix used for routing.
type Prefix string

// Strip removes the prefix from the given path and returns the stripped path.
func (p Prefix) Strip(path string) string {
	return CleanURIPath(strings.TrimPrefix(path, string(p)))
}

// CleanedPath is the path Workhorse routes on for a request whose escaped
// path is escapedPath: cleaned of . and .. elements, with the prefix stripped.
// escapedPath must be under the prefix (see Match); one that isn't comes back
// cleaned but otherwise unchanged. A handler that rewrites the path rewrites
// this one, so the rewrite can't differ from what routing matched.
func (p Prefix) CleanedPath(escapedPath string) string {
	return p.Strip(CleanURIPath(escapedPath))
}

// Match checks if the given path matches the prefix.
func (p Prefix) Match(path string) bool {
	pre := string(p)
	return strings.HasPrefix(path, pre) || path+"/" == pre
}

// CleanURIPath returns the canonical path for p, eliminating . and .. elements.
// Borrowed from: net/http/server.go
func CleanURIPath(p string) string {
	if p == "" {
		return "/"
	}
	if p[0] != '/' {
		p = "/" + p
	}
	np := path.Clean(p)
	// path.Clean removes trailing slash except for root;
	// put the trailing slash back if necessary.
	if p[len(p)-1] == '/' && np != "/" {
		np += "/"
	}
	return np
}
