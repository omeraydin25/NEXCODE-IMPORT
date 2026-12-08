package roundtripper

import (
	"crypto/tls"
	"crypto/x509"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"sync"
	"sync/atomic"
	"testing"

	"github.com/stretchr/testify/require"

	"gitlab.com/gitlab-org/gitlab/workhorse/internal/bodylimit"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/helper"
)

func TestMustParseAddress(t *testing.T) {
	successExamples := []struct{ address, scheme, expected string }{
		{"1.2.3.4:56", "http", "1.2.3.4:56"},
		{"[::1]:23", "http", "[::1]:23"},
		{"[fd00::5]", "https", "[fd00::5]:https"},
		{"4.5.6.7", "http", "4.5.6.7:http"},
		{"4.5.6.7", "https", "4.5.6.7:https"},
	}
	for i, example := range successExamples {
		t.Run(strconv.Itoa(i), func(t *testing.T) {
			require.Equal(t, example.expected, mustParseAddress(example.address, example.scheme))
		})
	}
}

func TestMustParseAddressPanic(t *testing.T) {
	panicExamples := []struct{ address, scheme string }{
		{"1.2.3.4", ""},
	}

	for i, panicExample := range panicExamples {
		t.Run(strconv.Itoa(i), func(t *testing.T) {
			defer func() {
				if r := recover(); r == nil {
					t.Fatal("expected panic")
				}
			}()
			mustParseAddress(panicExample.address, panicExample.scheme)
		})
	}
}

func TestGetBodyLimitMode(t *testing.T) {
	tests := []struct {
		name string
		env  string
		want bodylimit.Mode
	}{
		{"empty", "", bodylimit.ModeDisabled},
		{"disabled", "disabled", bodylimit.ModeDisabled},
		{"lowercase", "enforced", bodylimit.ModeEnforced},
		{"uppercase", "LOGGING", bodylimit.ModeLogging},
		{"unknown", "bogus", bodylimit.ModeDisabled},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			t.Setenv("WORKHORSE_REQUEST_LIMIT", tt.env)
			require.Equal(t, tt.want, getBodyLimitMode())
		})
	}
}

func TestSupportsHTTPBackend(t *testing.T) {
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(200)
		fmt.Fprint(w, "successful response")
	}))
	defer ts.Close()

	testNewBackendRoundTripper(t, ts, nil, "successful response")
}

func TestSupportsHTTPSBackend(t *testing.T) {
	ts := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(200)
		fmt.Fprint(w, "successful response")
	}))
	defer ts.Close()

	certpool := x509.NewCertPool()
	certpool.AddCert(ts.Certificate())
	tlsClientConfig := &tls.Config{
		RootCAs: certpool,
	}

	testNewBackendRoundTripper(t, ts, tlsClientConfig, "successful response")
}

func testNewBackendRoundTripper(t *testing.T, ts *httptest.Server, tlsClientConfig *tls.Config, expectedResponseBody string) {
	t.Helper()

	backend, err := url.Parse(ts.URL)
	require.NoError(t, err, "parse url")

	rt := newBackendRoundTripper(backend, "", 0, true, tlsClientConfig)

	req, err := http.NewRequest("GET", ts.URL+"/", nil)
	require.NoError(t, err, "build request")

	response, err := rt.RoundTrip(req)
	require.NoError(t, err, "perform roundtrip")
	defer response.Body.Close()

	body, err := io.ReadAll(response.Body)
	require.NoError(t, err)

	require.Equal(t, expectedResponseBody, string(body))
}

func TestWithMaxIdleConnsPerHostKeepsConnectionsOpen(t *testing.T) {
	const concurrent = 8

	for _, tc := range []struct {
		desc      string
		opts      []Option
		wantDials func(t *testing.T, dials int64)
	}{
		{
			desc: "default closes connections past two",
			wantDials: func(t *testing.T, dials int64) {
				require.Greater(t, dials, int64(concurrent))
			},
		},
		{
			desc: "WithMaxIdleConnsPerHost reuses them",
			opts: []Option{WithMaxIdleConnsPerHost(concurrent)},
			wantDials: func(t *testing.T, dials int64) {
				require.LessOrEqual(t, dials, int64(concurrent))
			},
		},
	} {
		t.Run(tc.desc, func(t *testing.T) {
			var dials atomic.Int64

			// Every request in a round waits for the others, so each round
			// holds concurrent connections at once.
			var round sync.WaitGroup

			ts := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
				round.Done()
				round.Wait()
				fmt.Fprint(w, "ok")
			}))
			ts.Config.ConnState = func(_ net.Conn, state http.ConnState) {
				if state == http.StateNew {
					dials.Add(1)
				}
			}
			ts.Start()
			t.Cleanup(ts.Close)

			rt := NewBackendRoundTripper(helper.URLMustParse(ts.URL), "", 0, false, tc.opts...)
			client := &http.Client{Transport: rt}

			// Reading a body to EOF waits until the transport has put its
			// connection back in the idle pool, so the next round can't race
			// that and dial an extra connection.

			for range 3 {
				round.Add(concurrent)

				var requests sync.WaitGroup
				for range concurrent {
					requests.Go(func() {
						resp, err := client.Get(ts.URL)
						if err != nil {
							t.Error(err)
							return
						}
						_, _ = io.Copy(io.Discard, resp.Body)
						resp.Body.Close()
					})
				}
				requests.Wait()
			}

			tc.wantDials(t, dials.Load())
		})
	}
}

func TestSupportsIPv6Backend(t *testing.T) {
	listener, err := net.Listen("tcp", "[::1]:0")
	if err != nil {
		t.Skipf("no IPv6 loopback: %v", err)
	}

	ts := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprint(w, "successful response")
	}))
	ts.Listener = listener
	ts.Start()
	defer ts.Close()

	testNewBackendRoundTripper(t, ts, nil, "successful response")
}

func TestWithMaxIdleConnsPerHostRaisesTheTransportCap(t *testing.T) {
	transport := http.DefaultTransport.(*http.Transport).Clone()
	require.Equal(t, 100, transport.MaxIdleConns)

	WithMaxIdleConnsPerHost(250)(transport)

	require.Equal(t, 250, transport.MaxIdleConnsPerHost)
	require.Equal(t, 250, transport.MaxIdleConns)
}
