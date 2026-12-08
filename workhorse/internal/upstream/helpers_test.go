package upstream

import (
	"net/http/httptest"
	"testing"

	redis "github.com/redis/go-redis/v9"
	"github.com/sirupsen/logrus"

	"gitlab.com/gitlab-org/gitlab/workhorse/internal/config"
)

// testDependencies returns a Dependencies with safe defaults for unit tests.
// Optional overrides can be applied via the with* helpers:
//
//	newUpstream(cfg, testDependencies(t, withShutdownChan(ch)), routes)
func testDependencies(_ *testing.T, opts ...func(*Dependencies)) Dependencies {
	deps := Dependencies{
		AccessLogger: logrus.StandardLogger(),
	}
	for _, opt := range opts {
		opt(&deps)
	}
	return deps
}

func withShutdownChan(ch <-chan struct{}) func(*Dependencies) {
	return func(d *Dependencies) {
		d.ShutdownChan = ch
	}
}

func withRdb(rdb *redis.Client) func(*Dependencies) {
	return func(d *Dependencies) {
		d.Rdb = rdb
	}
}

// startWorkhorseWithConfig serves Workhorse with cfg and the standard routes
// until the test ends.
func startWorkhorseWithConfig(t *testing.T, cfg *config.Config, opts ...func(*Dependencies)) *httptest.Server {
	t.Helper()

	shutdownChan := make(chan struct{})
	ws := httptest.NewServer(newUpstream(*cfg, testDependencies(t, append(opts, withShutdownChan(shutdownChan))...), configureRoutes))
	t.Cleanup(func() {
		close(shutdownChan)
		ws.Close()
	})

	return ws
}
