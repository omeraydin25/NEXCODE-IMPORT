package upstream

import (
	"bytes"
	"encoding/base64"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/redis/go-redis/v9"
	"github.com/sirupsen/logrus"
	logrustest "github.com/sirupsen/logrus/hooks/test"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"

	"gitlab.com/gitlab-org/gitlab/workhorse/internal/bodylimit"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/config"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/gitway"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/helper"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/helper/nginx"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/loadshedding"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/puma"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/secret"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/testhelper"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/upstream/roundtripper"
)

func TestAdminGeoPathsWithGeoProxy(t *testing.T) {
	testCases := []testCase{
		{"Regular admin/geo", "/admin/geo", "Geo primary received request to path /admin/geo"},
		{"Specific object replication", "/admin/geo/replication/object_type", "Geo primary received request to path /admin/geo/replication/object_type"},
		{"Specific object replication per-site", "/admin/geo/sites/2/replication/object_type", "Geo primary received request to path /admin/geo/sites/2/replication/object_type"},
		{"Projects replication per-site", "/admin/geo/sites/2/replication/projects", "Geo primary received request to path /admin/geo/sites/2/replication/projects"},
		{"Designs replication per-site", "/admin/geo/sites/2/replication/designs", "Geo primary received request to path /admin/geo/sites/2/replication/designs"},
		{"Projects replication", "/admin/geo/replication/projects", "Local Rails server received request to path /admin/geo/replication/projects"},
		{"Projects replication subpaths", "/admin/geo/replication/projects/2", "Local Rails server received request to path /admin/geo/replication/projects/2"},
		{"Designs replication", "/admin/geo/replication/designs", "Local Rails server received request to path /admin/geo/replication/designs"},
		{"Designs replication subpaths", "/admin/geo/replication/designs/3", "Local Rails server received request to path /admin/geo/replication/designs/3"},
	}

	runTestCasesWithGeoProxyEnabled(t, testCases)
}

func TestApiGeoPathsWithGeoProxy(t *testing.T) {
	testCases := []testCase{
		{"Geo replication endpoint", "/api/v4/geo_replication", "Local Rails server received request to path /api/v4/geo_replication"},
		{"Geo GraphQL endpoint", "/api/v4/geo/graphql", "Local Rails server received request to path /api/v4/geo/graphql"},
		{"Current geo node failures", "/api/v4/geo_nodes/current/failures", "Local Rails server received request to path /api/v4/geo_nodes/current/failures"},
		{"Current geo sites failures", "/api/v4/geo_sites/current/failures", "Local Rails server received request to path /api/v4/geo_sites/current/failures"},
	}

	runTestCasesWithGeoProxyEnabled(t, testCases)
}

func TestProjectNotExistingGitHttpPullWithGeoProxy(t *testing.T) {
	testCases := []testCase{
		{"secondary info/refs", "/group/project.git/info/refs", "Local Rails server received request to path /group/project.git/info/refs"},
		{"primary info/refs", "/-/from_secondary/2/group/project.git/info/refs", "Geo primary received request to path /-/from_secondary/2/group/project.git/info/refs"},
		{"primary upload-pack", "/-/from_secondary/2/group/project.git/git-upload-pack", "Geo primary received request to path /-/from_secondary/2/group/project.git/git-upload-pack"},
	}

	runTestCasesWithGeoProxyEnabled(t, testCases)
}

func TestGitwayRepositoryAPIWithGeoProxy(t *testing.T) {
	// A clone under /api/repository/ looks like a project's to the local git
	// routes, but its token is gitway's, so only the primary can serve it.
	testCases := []testCase{
		{"anonymous clone info/refs", "/api/repository.git/info/refs", "Geo primary received request to path /api/repository.git/info/refs"},
		{"named clone info/refs", "/api/repository/group/project.git/info/refs", "Geo primary received request to path /api/repository/group/project.git/info/refs"},
		{"operation", "/api/repository/files", "Geo primary received request to path /api/repository/files"},
	}

	runTestCasesWithGeoProxyEnabled(t, testCases)

	contentType := "application/x-git-upload-pack-request"
	testCasesPost := []testCasePost{
		{testCase{"anonymous clone upload-pack", "/api/repository.git/git-upload-pack", "Geo primary received request to path /api/repository.git/git-upload-pack"}, contentType, strings.NewReader("0000")},
		{testCase{"named clone upload-pack", "/api/repository/group/project.git/git-upload-pack", "Geo primary received request to path /api/repository/group/project.git/git-upload-pack"}, contentType, strings.NewReader("0000")},
	}

	runTestCasesWithGeoProxyEnabledPost(t, testCasesPost)
}

func TestProjectNotExistingGitHttpPushWithGeoProxy(t *testing.T) {
	testCases := []testCase{
		{"secondary info/refs", "/group/project.git/info/refs", "Local Rails server received request to path /group/project.git/info/refs"},
		{"primary info/refs", "/-/from_secondary/2/group/project.git/info/refs", "Geo primary received request to path /-/from_secondary/2/group/project.git/info/refs"},
		{"primary receive-pack", "/-/from_secondary/2/group/project.git/git-receive-pack", "Geo primary received request to path /-/from_secondary/2/group/project.git/git-receive-pack"},
	}

	runTestCasesWithGeoProxyEnabled(t, testCases)
}

func TestProjectNotExistingGitSSHWithGeoProxy(t *testing.T) {
	testCases := []testCase{
		{"GitLab Shell call to authorized-keys", "/api/v4/internal/authorized_keys", "Local Rails server received request to path /api/v4/internal/authorized_keys"},
		{"GitLab Shell call to allowed", "/api/v4/internal/allowed", "Local Rails server received request to path /api/v4/internal/allowed"},
	}

	runTestCasesWithGeoProxyEnabled(t, testCases)
}

func TestAssetsServedLocallyWithGeoProxy(t *testing.T) {
	path := "/assets/static.txt"
	content := "local geo asset"
	testhelper.SetupStaticFileHelper(t, path, content, testDocumentRoot)

	testCases := []testCase{
		{"assets path", "/assets/static.txt", "local geo asset"},
	}

	runTestCasesWithGeoProxyEnabled(t, testCases)
}

func TestLfsBatchSecondaryGitSSHPullWithGeoProxy(t *testing.T) {
	body := bytes.NewBuffer([]byte(`{"operation":"download","objects": [{"oid":"fakeoid", "size":10}], "transfers":["basic", "ssh","lfs-standalone-file"],"ref":{"name":"refs/heads/fakeref"},"hash_algo":"sha256"}`))
	contentType := "application/vnd.git-lfs+json; charset=utf-8"
	testCases := []testCasePost{
		{testCase{"GitLab Shell call to /group/project.git/info/lfs/objects/batch", "/group/project.git/info/lfs/objects/batch", "Local Rails server received request to path /group/project.git/info/lfs/objects/batch"}, contentType, body},
	}

	runTestCasesWithGeoProxyEnabledPost(t, testCases)
}

func TestAllowedProxyRoute(t *testing.T) {
	testCases := []testCasePost{
		{testCase{"POST to /api/v4/internal/allowed", "/api/v4/internal/allowed", "Local Rails server received request to path /api/v4/internal/allowed"}, "application/json", nil},
	}

	railsServer := startRailsServer(t, nil)

	ws, _ := startWorkhorseServer(t, railsServer.URL, true)

	runTestCasesPost(t, ws, testCases)
}

func TestOAuthRegisterRoute(t *testing.T) {
	const (
		registerPath        = "/oauth/register"
		registerRoutingPath = "/api/v4/internal/workhorse/register_routing"
		registerBody        = `{"client_name":"MCP Client","redirect_uris":["http://localhost:1234/cb"]}`
		railsAnswer         = "Local Rails server received request to path " + registerPath
		iamAnswer           = "IAM received request to path " + registerPath
	)

	testhelper.ConfigureSecret()

	var routingDecision string
	railsServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == registerRoutingPath {
			// PreAuthorize only parses the decision when the response carries
			// the Workhorse API content type.
			w.Header().Set("Content-Type", "application/vnd.gitlab-workhorse+json")
			fmt.Fprintf(w, `{"destination":%q}`, routingDecision)
			return
		}
		fmt.Fprintf(w, "Local Rails server received request to path %s", r.URL.Path)
	}))
	t.Cleanup(railsServer.Close)

	var iamPath, iamBody string
	iamServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, _ := io.ReadAll(r.Body)
		iamPath, iamBody = r.URL.Path, string(raw)

		w.WriteHeader(http.StatusCreated)
		fmt.Fprint(w, iamAnswer)
	}))
	t.Cleanup(iamServer.Close)

	tests := []struct {
		name          string
		method        string
		iamServiceURL *url.URL
		decision      string
		wantStatus    int
		wantBody      string
	}{
		{"POST goes to IAM on an iam decision", http.MethodPost, helper.URLMustParse(iamServer.URL), "iam", http.StatusCreated, iamAnswer},
		{"POST stays on Rails on a rails decision", http.MethodPost, helper.URLMustParse(iamServer.URL), "rails", http.StatusOK, railsAnswer},
		{"POST stays on Rails when IAMServiceURL is unset", http.MethodPost, nil, "iam", http.StatusOK, railsAnswer},
		{"GET stays on Rails", http.MethodGet, helper.URLMustParse(iamServer.URL), "iam", http.StatusOK, railsAnswer},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			iamPath, iamBody = "", ""
			routingDecision = tt.decision
			cfg := newUpstreamConfig(railsServer.URL)
			cfg.IAMServiceURL = tt.iamServiceURL

			shutdownChan := make(chan struct{})
			ws := httptest.NewServer(newUpstream(*cfg, testDependencies(t, withShutdownChan(shutdownChan)), configureRoutes))
			t.Cleanup(func() {
				close(shutdownChan)
				ws.Close()
			})

			req, err := http.NewRequest(tt.method, ws.URL+registerPath, strings.NewReader(registerBody))
			require.NoError(t, err)
			req.Header.Set("Content-Type", "application/json")

			resp, err := http.DefaultClient.Do(req)
			require.NoError(t, err)
			defer resp.Body.Close()

			body, err := io.ReadAll(resp.Body)
			require.NoError(t, err)
			require.Equal(t, tt.wantStatus, resp.StatusCode)
			require.Equal(t, tt.wantBody, string(body))
			if tt.wantBody == iamAnswer {
				require.Equal(t, registerPath, iamPath)
				require.JSONEq(t, registerBody, iamBody)
			}
		})
	}
}

func TestOAuthAuthorizeDeviceRouteStaysOnRails(t *testing.T) {
	const (
		devicePath  = "/oauth/authorize_device"
		routingPath = "/api/v4/internal/workhorse/oauth_routing"
	)

	testhelper.ConfigureSecret()

	var routingCalls int
	railsServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == routingPath {
			routingCalls++
			w.Header().Set("Content-Type", "application/vnd.gitlab-workhorse+json")
			fmt.Fprint(w, `{"destination":"iam"}`)
			return
		}
		fmt.Fprintf(w, "Local Rails server received request to path %s", r.URL.Path)
	}))
	t.Cleanup(railsServer.Close)

	var iamCalls int
	iamServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		iamCalls++
		w.WriteHeader(http.StatusNotFound)
	}))
	t.Cleanup(iamServer.Close)

	cfg := newUpstreamConfig(railsServer.URL)
	cfg.IAMServiceURL = helper.URLMustParse(iamServer.URL)

	shutdownChan := make(chan struct{})
	ws := httptest.NewServer(newUpstream(*cfg, testDependencies(t, withShutdownChan(shutdownChan)), configureRoutes))
	t.Cleanup(func() {
		close(shutdownChan)
		ws.Close()
	})

	tests := []struct {
		name   string
		method string
		query  string
		body   string
	}{
		{"GET", http.MethodGet, "?client_id=app-uid", ""},
		{"POST", http.MethodPost, "", "client_id=app-uid&scope=read"},
		{"POST with an IAM flow verifier", http.MethodPost, "?login_verifier=lv_abc", "client_id=app-uid"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			routingCalls, iamCalls = 0, 0

			req, err := http.NewRequest(tt.method, ws.URL+devicePath+tt.query, strings.NewReader(tt.body))
			require.NoError(t, err)
			req.Header.Set("Content-Type", "application/x-www-form-urlencoded")

			resp, err := http.DefaultClient.Do(req)
			require.NoError(t, err)
			defer resp.Body.Close()

			body, err := io.ReadAll(resp.Body)
			require.NoError(t, err)
			require.Equal(t, http.StatusOK, resp.StatusCode)
			require.Equal(t, "Local Rails server received request to path "+devicePath, string(body))
			require.Zero(t, routingCalls, "device authorization must not ask oauth_routing")
			require.Zero(t, iamCalls, "device authorization must not reach IAM")
		})
	}
}

func TestProviderCallbackRoute(t *testing.T) {
	railsServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "Rails received %s", r.URL.Path)
	}))
	t.Cleanup(railsServer.Close)

	iamServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, "IAM received %s", r.URL.Path)
	}))
	t.Cleanup(iamServer.Close)

	const (
		callbackPath = "/users/auth/github/callback"
		rails        = "Rails"
	)
	iamURL := helper.URLMustParse(iamServer.URL)

	tests := []struct {
		name          string
		path          string
		iamServiceURL *url.URL
		wantBackend   string
		method        string
		noCookie      bool
		deployPage    bool
	}{
		{"matching state cookie goes to IAM", callbackPath, iamURL, "IAM", http.MethodGet, false, false},
		{"iam_ provider stays on Rails", "/users/auth/iam_github/callback", iamURL, rails, http.MethodGet, false, false},
		{"stays on Rails when IAMServiceURL is unset", callbackPath, nil, rails, http.MethodGet, false, false},
		{"POST with matching cookie stays on Rails", callbackPath, iamURL, rails, http.MethodPost, false, false},
		{"Rails leg serves the deploy page", callbackPath, iamURL, "", http.MethodGet, true, true},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			cfg := newUpstreamConfig(railsServer.URL)
			cfg.IAMServiceURL = tt.iamServiceURL
			if tt.deployPage {
				cfg.DocumentRoot = t.TempDir()
				require.NoError(t, os.WriteFile(filepath.Join(cfg.DocumentRoot, "index.html"), []byte("Deploy page"), 0600))
			}

			shutdownChan := make(chan struct{})
			ws := httptest.NewServer(newUpstream(*cfg, testDependencies(t, withShutdownChan(shutdownChan)), configureRoutes))
			t.Cleanup(func() {
				close(shutdownChan)
				ws.Close()
			})

			req, err := http.NewRequest(tt.method, ws.URL+tt.path+"?code=c&state=s1", nil)
			require.NoError(t, err)
			if !tt.noCookie {
				req.AddCookie(&http.Cookie{Name: "iam_oauth_state", Value: "s1"})
			}

			resp, err := http.DefaultClient.Do(req)
			require.NoError(t, err)
			defer resp.Body.Close()

			body, err := io.ReadAll(resp.Body)
			require.NoError(t, err)
			want := tt.wantBackend + " received " + tt.path
			if tt.deployPage {
				want = "Deploy page"
			}
			require.Equal(t, want, string(body))
		})
	}
}

func TestAllowedProxyRouteWithRateLimitCache(t *testing.T) {
	var requestCount atomic.Int32
	railsServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		current := requestCount.Add(1)
		if current <= 2 {
			w.Header().Set("Enable-Workhorse-Circuit-Breaker", "true")
			w.Header().Set("Retry-After", "60")
			w.WriteHeader(http.StatusTooManyRequests)
		} else {
			w.WriteHeader(http.StatusOK)
		}
	}))
	defer railsServer.Close()

	rdb := initRdb(t)

	config := newUpstreamConfig(railsServer.URL)
	config.CircuitBreakerConfig.Enabled = true

	shutdownChan := make(chan struct{})
	dependencies := testDependencies(t, withRdb(rdb), withShutdownChan(shutdownChan))
	upstreamHandler := newUpstream(*config, dependencies, configureRoutes)
	ws := httptest.NewServer(upstreamHandler)

	t.Cleanup(func() {
		close(shutdownChan)
		ws.Close()
	})

	// The first request receives a 429 from the server with Retry-After header,
	// which caches the block for this user.
	// Subsequent should be blocked by the cache and not reach the server.
	for range 3 {
		resp, err := http.Post(ws.URL+"/api/v4/internal/allowed", "application/json",
			bytes.NewBufferString(`{"key_id":"test_key"}`))

		require.NoError(t, err)
		defer resp.Body.Close()

		assert.Equal(t, http.StatusTooManyRequests, resp.StatusCode)
	}
}

// testRedisDB is the Redis database number used by this package's tests.
// Each package uses a unique number to avoid interference when tests run in parallel.
const testRedisDB = 3

func initRdb(t *testing.T) *redis.Client {
	return testhelper.SetupRedis(t, testRedisDB)
}

func TestWsRoutesRequireWebsocketUpgrade(t *testing.T) {
	railsServer := startRailsServer(t, nil)
	ws, _ := startWorkhorseServer(t, railsServer.URL, false)

	wsRoutes := []struct {
		name string
		path string
	}{
		{"ActionCable", "/-/cable"},
		{"environment terminal", "/group/project/-/environments/1/terminal.ws"},
		{"job terminal", "/group/project/-/jobs/123/terminal.ws"},
		{"job proxy", "/group/project/-/jobs/456/proxy.ws"},
		{"Duo Workflow", "/api/v4/ai/duo_workflows/ws"},
	}

	for _, route := range wsRoutes {
		t.Run(route.name+" rejects non-websocket request", func(t *testing.T) {
			resp, err := http.Get(ws.URL + route.path)
			require.NoError(t, err)
			defer resp.Body.Close()
			require.Equal(t, http.StatusBadRequest, resp.StatusCode)
		})

		t.Run(route.name+" allows websocket upgrade request", func(t *testing.T) {
			req, err := http.NewRequest("GET", ws.URL+route.path, nil)
			require.NoError(t, err)
			req.Header.Set("Connection", "upgrade")
			req.Header.Set("Upgrade", "websocket")

			resp, err := http.DefaultClient.Do(req)
			require.NoError(t, err)
			defer resp.Body.Close()
			require.Equal(t, http.StatusOK, resp.StatusCode)
		})
	}
}

func TestTerraformStateLockUnlockBodyLimit(t *testing.T) {
	// Echo the body so a subtest can check that Workhorse forwarded all of it.
	railsServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, err := io.ReadAll(r.Body)
		if err != nil {
			http.Error(w, err.Error(), http.StatusBadRequest)
			return
		}
		w.Write(body)
	}))
	t.Cleanup(railsServer.Close)
	ws, _ := startWorkhorseServer(t, railsServer.URL, false)

	url := ws.URL + "/api/v4/projects/123/terraform/state/mystate/lock"

	tests := []struct {
		desc      string
		method    string
		smallBody string
	}{
		{"lock", http.MethodPost, `{"ID":"abc","Operation":"OperationTypePlan","Info":"","Who":"user","Version":"1.5.0","Created":"2024-01-01T00:00:00Z","Path":""}`},
		{"unlock", http.MethodDelete, `{"ID":"abc"}`},
	}

	for _, tt := range tests {
		t.Run(tt.desc, func(t *testing.T) {
			t.Run("small body is allowed", func(t *testing.T) {
				req, err := http.NewRequest(tt.method, url, bytes.NewReader([]byte(tt.smallBody)))
				require.NoError(t, err)
				req.Header.Set("Content-Type", "application/json")

				resp, err := http.DefaultClient.Do(req)
				require.NoError(t, err)
				defer resp.Body.Close()

				require.Equal(t, http.StatusOK, resp.StatusCode)
			})

			t.Run("body of exactly the limit is allowed", func(t *testing.T) {
				body := bytes.Repeat([]byte("a"), 4*1024)
				req, err := http.NewRequest(tt.method, url, bytes.NewReader(body))
				require.NoError(t, err)
				req.Header.Set("Content-Type", "application/json")

				resp, err := http.DefaultClient.Do(req)
				require.NoError(t, err)
				defer resp.Body.Close()

				require.Equal(t, http.StatusOK, resp.StatusCode)
				received, err := io.ReadAll(resp.Body)
				require.NoError(t, err)
				require.Len(t, received, len(body), "the backend received a different number of bytes")
				require.Equal(t, body, received)
			})

			t.Run("oversized body is rejected with 413 Request Entity Too Large", func(t *testing.T) {
				req, err := http.NewRequest(tt.method, url, bytes.NewReader(bytes.Repeat([]byte("a"), 5*1024)))
				require.NoError(t, err)
				req.Header.Set("Content-Type", "application/json")

				resp, err := http.DefaultClient.Do(req)
				require.NoError(t, err)
				defer resp.Body.Close()

				require.Equal(t, http.StatusRequestEntityTooLarge, resp.StatusCode)
			})
		})
	}
}

func TestAccessLogBodyLimitMode(t *testing.T) {
	logger, hook := logrustest.NewNullLogger()

	globalRoute := routeMetadata{`\A/global\z`, "global", railsBackend}
	loggingRoute := routeMetadata{`\A/logging\z`, "logging", railsBackend}
	noLimitRoute := routeMetadata{`\A/no-limit\z`, "no_limit", railsBackend}

	shutdownChan := make(chan struct{})
	t.Cleanup(func() { close(shutdownChan) })

	deps := testDependencies(t, withShutdownChan(shutdownChan), func(d *Dependencies) {
		d.AccessLogger = logger
	})
	u := newUpstream(config.Config{}, deps, func(u *upstream) {
		u.Routes = []routeEntry{
			handleRouteWithMatchers(u, globalRoute),
			handleRouteWithMatchers(u, loggingRoute, withBodyLimitMode(bodylimit.ModeLogging)),
			handleRouteWithMatchers(u, noLimitRoute, withBodyLimit(0)),
		}
	})

	tests := []struct {
		name      string
		path      string
		bodyLimit int64
		mode      string
	}{
		{"global mode", "/global", 100 * 1024 * 1024, roundtripper.GlobalBodyLimitMode().String()},
		{"route mode", "/logging", 100 * 1024 * 1024, "logging"},
		{"no body limit", "/no-limit", 0, "disabled"},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			hook.Reset()

			w := httptest.NewRecorder()
			u.ServeHTTP(w, httptest.NewRequest(http.MethodGet, tt.path, nil))
			require.Equal(t, http.StatusOK, w.Code)

			entry := hook.LastEntry()
			require.NotNil(t, entry)
			require.Equal(t, tt.bodyLimit, entry.Data["body_limit"])
			require.Equal(t, tt.mode, entry.Data["body_limit_mode"])
		})
	}
}

// startGitwayWorkhorse starts Workhorse in front of railsServer, routing the
// repository API to gitwayURL when it is set.
func startGitwayWorkhorse(t *testing.T, railsServer *httptest.Server, gitwayURL string, opts ...func(*Dependencies)) *httptest.Server {
	t.Helper()

	cfg := newUpstreamConfig(railsServer.URL)
	if gitwayURL != "" {
		cfg.Gitway = &config.GitwayConfig{URL: config.TomlURL{URL: *helper.URLMustParse(gitwayURL)}}
	}

	return startWorkhorseWithConfig(t, cfg, opts...)
}

// startFakeGitway serves reply as gitway until the test ends.
func startFakeGitway(t *testing.T, reply http.HandlerFunc) *httptest.Server {
	t.Helper()

	gitwayServer := httptest.NewServer(reply)
	t.Cleanup(gitwayServer.Close)

	return gitwayServer
}

func TestGitwayRepositoryRoute(t *testing.T) {
	testhelper.ConfigureSecret()

	railsServer := startRailsServer(t, nil)

	type gitwayRequest struct {
		requestURI string
		header     http.Header
		body       string
	}

	tests := []struct {
		desc     string
		toGitway bool // whether [gitway] is set
		method   string
		path     string
		body     io.Reader
		wantURI  string // the request gitway gets, or "" when Rails answers
		wantBody string
	}{
		{
			desc:     "a read goes to gitway",
			toGitway: true,
			method:   http.MethodGet,
			path:     "/api/repository/files?ref=main&path=a",
			wantURI:  "/v1/files?ref=main&path=a",
		},
		{
			desc:     "a write goes to gitway with its body",
			toGitway: true,
			method:   http.MethodPost,
			path:     "/api/repository/commits",
			body:     strings.NewReader(`{"branch":"main"}`),
			wantURI:  "/v1/commits",
			wantBody: `{"branch":"main"}`,
		},
		{
			desc:     "a chunked write goes to gitway with its body",
			toGitway: true,
			method:   http.MethodPost,
			path:     "/api/repository/commits",
			body:     io.MultiReader(strings.NewReader(`{"branch":`), strings.NewReader(`"main"}`)),
			wantURI:  "/v1/commits",
			wantBody: `{"branch":"main"}`,
		},
		{
			// gitway's routes come first, so a clone reaches gitway rather than
			// the git routes, whose pattern matches any path with .git/ in it.
			desc:     "a clone's ref advertisement goes to gitway",
			toGitway: true,
			method:   http.MethodGet,
			path:     "/api/repository.git/info/refs?service=git-upload-pack",
			wantURI:  "/v1/repository.git/info/refs?service=git-upload-pack",
		},
		{
			desc:     "a clone's negotiation goes to gitway with its body",
			toGitway: true,
			method:   http.MethodPost,
			path:     "/api/repository.git/git-upload-pack",
			body:     strings.NewReader("0009done\n"),
			wantURI:  "/v1/repository.git/git-upload-pack",
			wantBody: "0009done\n",
		},
		{
			desc:     "a clone that names its repository goes to gitway",
			toGitway: true,
			method:   http.MethodGet,
			path:     "/api/repository/group/project.git/info/refs?service=git-upload-pack",
			wantURI:  "/v1/repository/group/project.git/info/refs?service=git-upload-pack",
		},
		{
			desc:     "a project's repository API stays on Rails",
			toGitway: true,
			method:   http.MethodGet,
			path:     "/api/v4/projects/1/repository/files/a/raw",
		},
		{
			desc:   "without a [gitway] section, Rails answers",
			method: http.MethodGet,
			path:   "/api/repository/files?path=a",
		},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			gitwayRequests := make(chan gitwayRequest, 4)
			gitwayServer := startFakeGitway(t, func(w http.ResponseWriter, r *http.Request) {
				body, _ := io.ReadAll(r.Body)
				gitwayRequests <- gitwayRequest{requestURI: r.RequestURI, header: r.Header.Clone(), body: string(body)}

				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusCreated)
				fmt.Fprint(w, `[{"path":"a"}]`)
			})

			gitwayURL := ""
			if tc.toGitway {
				gitwayURL = gitwayServer.URL
			}
			ws := startGitwayWorkhorse(t, railsServer, gitwayURL)

			req, err := http.NewRequest(tc.method, ws.URL+tc.path, tc.body)
			require.NoError(t, err)
			req.Header.Set("Authorization", "Bearer token")

			resp, err := http.DefaultClient.Do(req)
			require.NoError(t, err)
			defer resp.Body.Close()

			body, err := io.ReadAll(resp.Body)
			require.NoError(t, err)

			if tc.wantURI == "" {
				require.Equal(t, http.StatusOK, resp.StatusCode)
				require.Equal(t, "Local Rails server received request to path "+req.URL.Path, string(body))
				require.Empty(t, gitwayRequests)
				return
			}

			require.Equal(t, http.StatusCreated, resp.StatusCode)
			require.JSONEq(t, `[{"path":"a"}]`, string(body))
			require.Equal(t, "no", resp.Header.Get(nginx.ResponseBufferHeader))

			got := <-gitwayRequests
			require.Equal(t, tc.wantURI, got.requestURI)
			require.Equal(t, "Bearer token", got.header.Get("Authorization"))
			require.Empty(t, got.header.Get(secret.RequestHeader), "Rails' signed header never goes to gitway")
			require.Equal(t, tc.wantBody, got.body)
		})
	}
}

// routedPattern is the pattern of the route Workhorse picks for r, with gitway
// configured or not.
func routedPattern(t *testing.T, withGitway bool, r *http.Request) string {
	t.Helper()

	cfg := newUpstreamConfig("http://rails.invalid")
	if withGitway {
		cfg.Gitway = &config.GitwayConfig{URL: config.TomlURL{URL: *helper.URLMustParse("http://gitway.invalid")}}
	}

	shutdownChan := make(chan struct{})
	t.Cleanup(func() { close(shutdownChan) })

	var u *upstream
	newUpstream(*cfg, testDependencies(t, withShutdownChan(shutdownChan)), func(up *upstream) {
		configureRoutes(up)
		u = up
	})

	route := u.findRoute(r.URL.Path, r)
	require.NotNil(t, route, r.URL.Path)

	return route.regex.String()
}

func TestGitwayRoutesComeFirst(t *testing.T) {
	tests := []struct {
		desc        string
		method      string
		path        string
		contentType string
		withoutWant string // the route that takes path without gitway's routes
	}{
		{
			desc:        "an operation, which the API route would take",
			method:      http.MethodGet,
			path:        "/api/repository/files",
			withoutWant: apiPattern,
		},
		{
			desc:        "a clone's ref advertisement, which the git routes would take",
			method:      http.MethodGet,
			path:        "/api/repository.git/info/refs",
			withoutWant: gitProjectPattern + `info/refs\z`,
		},
		{
			desc:        "a clone's negotiation, which the git routes would take",
			method:      http.MethodPost,
			path:        "/api/repository.git/git-upload-pack",
			contentType: "application/x-git-upload-pack-request",
			withoutWant: gitProjectPattern + `git-upload-pack\z`,
		},
		{
			desc:        "a named clone, which the git routes would take",
			method:      http.MethodGet,
			path:        "/api/repository/group/project.git/info/refs",
			withoutWant: gitProjectPattern + `info/refs\z`,
		},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			r := httptest.NewRequest(tc.method, tc.path, nil)
			r.Header.Set("Content-Type", tc.contentType)

			require.Equal(t, gitway.RoutePattern, routedPattern(t, true, r))
			require.Equal(t, tc.withoutWant, routedPattern(t, false, r))
		})
	}
}

func TestGitwayRouteLeavesOtherPathsAlone(t *testing.T) {
	for _, path := range []string{
		"/api/repository",
		"/api/repository.git",
		"/api/repositoryfoo/files",
		"/api/repository.gitfoo/info/refs",
		"/api/repositories/files",
		"/api/v4/repositories/group%2Fproject/files",
	} {
		t.Run(path, func(t *testing.T) {
			require.Equal(t, apiPattern, routedPattern(t, true, httptest.NewRequest(http.MethodGet, path, nil)))
		})
	}
}

// TestGitwayRepositoryRouteReturnsGitwayResponseUnchanged checks Workhorse
// leaves gitway's response alone: it acts on these headers, content types and
// error statuses in a response from Rails, and must not in one from gitway.
func TestGitwayRepositoryRouteReturnsGitwayResponseUnchanged(t *testing.T) {
	testhelper.ConfigureSecret()

	var sendURLHits atomic.Int32
	sendURLTarget := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		sendURLHits.Add(1)
		fmt.Fprint(w, "fetched for gitway")
	}))
	t.Cleanup(sendURLTarget.Close)

	sendFile := filepath.Join(t.TempDir(), "secret")
	require.NoError(t, os.WriteFile(sendFile, []byte("served for gitway"), 0o600))

	// A Rails 503 that isn't JSON would be replaced by this page.
	documentRoot := t.TempDir()
	require.NoError(t, os.WriteFile(filepath.Join(documentRoot, "503.html"), []byte("<html>GitLab is unavailable</html>"), 0o600))

	const okBody = `{"ok":true}`

	tests := []struct {
		desc        string
		header      string
		value       string
		contentType string
		status      int
		body        string
	}{
		{
			desc:        "send-data",
			header:      "Gitlab-Workhorse-Send-Data",
			value:       "send-url:" + base64.URLEncoding.EncodeToString([]byte(fmt.Sprintf(`{"URL":%q}`, sendURLTarget.URL))),
			contentType: "application/json",
			status:      http.StatusOK,
			body:        okBody,
		},
		{
			desc:        "sendfile",
			header:      "X-Sendfile",
			value:       sendFile,
			contentType: "application/json",
			status:      http.StatusOK,
			body:        okBody,
		},
		{
			desc:        "a Workhorse API response",
			contentType: "application/vnd.gitlab-workhorse+json",
			status:      http.StatusOK,
			body:        okBody,
		},
		{
			desc:        "an error status Workhorse would replace with a page",
			contentType: "text/plain",
			status:      http.StatusServiceUnavailable,
			body:        "gitway is unavailable",
		},
	}

	for _, tc := range tests {
		t.Run(tc.desc, func(t *testing.T) {
			gitwayServer := startFakeGitway(t, func(w http.ResponseWriter, _ *http.Request) {
				w.Header().Set("Content-Type", tc.contentType)
				if tc.header != "" {
					w.Header().Set(tc.header, tc.value)
				}
				w.WriteHeader(tc.status)
				fmt.Fprint(w, tc.body)
			})

			cfg := newUpstreamConfig(startRailsServer(t, nil).URL)
			cfg.DocumentRoot = documentRoot
			cfg.Gitway = &config.GitwayConfig{URL: config.TomlURL{URL: *helper.URLMustParse(gitwayServer.URL)}}
			ws := startWorkhorseWithConfig(t, cfg)

			resp, err := http.Get(ws.URL + "/api/repository/files?path=a")
			require.NoError(t, err)
			defer resp.Body.Close()

			body, err := io.ReadAll(resp.Body)
			require.NoError(t, err)
			require.Equal(t, tc.status, resp.StatusCode)
			require.Equal(t, tc.body, string(body))
			require.Zero(t, sendURLHits.Load())
		})
	}
}

func TestGitwayRepositoryRouteSkipsLoadShedding(t *testing.T) {
	testhelper.ConfigureSecret()

	gitwayServer := startFakeGitway(t, func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprint(w, "gitway")
	})

	shedder := loadshedding.NewLoadShedder(&config.LoadSheddingConfig{
		BacklogThreshold: 1, BacklogHysteresis: 0.5, RetryAfterSeconds: 5, StatusCode: http.StatusServiceUnavailable,
	}, logrus.StandardLogger(), prometheus.NewRegistry())
	shedder.UpdateBacklog(&puma.ControlResponse{WorkerStatus: []puma.Worker{{LastStatus: puma.WorkerStatus{Backlog: 10}}}})
	require.True(t, shedder.ShouldShedLoad())

	ws := startGitwayWorkhorse(t, startRailsServer(t, nil), gitwayServer.URL, func(d *Dependencies) {
		d.LoadShedder = shedder
	})

	for path, wantStatus := range map[string]int{
		"/api/repository/files?path=a": http.StatusOK,
		"/api/v4/projects/1":           http.StatusServiceUnavailable,
	} {
		resp, err := http.Get(ws.URL + path)
		require.NoError(t, err)
		resp.Body.Close()
		require.Equal(t, wantStatus, resp.StatusCode, path)
	}
}
