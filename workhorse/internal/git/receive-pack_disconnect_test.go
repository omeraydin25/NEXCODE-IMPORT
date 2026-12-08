package git

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/stretchr/testify/require"

	"gitlab.com/gitlab-org/gitaly/v19/proto/go/gitalypb"
)

const (
	reportStatus      = "000eunpack ok\n0019ok refs/heads/main\n0000"
	postReceiveOutput = "0020\x02View merge request for main\n0000"
)

// postReceiveMock simulates PostReceivePack: it reads the whole request,
// sends report-status, then "runs post-receive" until release is closed and
// sends the hook's output. It records whether its context was canceled first.
func postReceiveMock(release <-chan struct{}, canceled chan<- error, done chan<- struct{}) *mockReceivePackServer {
	return &mockReceivePackServer{
		receivePackFunc: func(stream gitalypb.SmartHTTPService_PostReceivePackServer) error {
			for {
				_, err := stream.Recv()
				if errors.Is(err, io.EOF) {
					break
				}
				if err != nil {
					canceled <- err
					return err
				}
			}
			if err := stream.Send(&gitalypb.PostReceivePackResponse{Data: []byte(reportStatus)}); err != nil {
				return err
			}

			select {
			case <-release:
			case <-stream.Context().Done():
				canceled <- stream.Context().Err()
				return stream.Context().Err()
			}

			defer close(done)
			return stream.Send(&gitalypb.PostReceivePackResponse{Data: []byte(postReceiveOutput)})
		},
	}
}

type handlerResult struct {
	err error
}

// startReceivePackHTTPServer also returns each request's context, so tests can
// tell when the server has noticed a client disconnect.
func startReceivePackHTTPServer(t *testing.T, gitalyAddr string) (*httptest.Server, <-chan handlerResult, <-chan context.Context) {
	t.Helper()

	results := make(chan handlerResult, 1)
	requests := make(chan context.Context, 1)
	a := apiResponseFixture(gitalyAddr)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests <- r.Context()
		_, err := handleReceivePack(NewHTTPResponseWriter(w), r, a)
		results <- handlerResult{err: err}
	}))
	t.Cleanup(server.Close)

	return server, results, requests
}

// A client that hangs up right after reading report-status, as go-git does,
// must not cancel the push: GitLab records it in the post-receive hook, which
// git-receive-pack(1) runs after sending report-status.
func TestHandleReceivePack_ClientDisconnectAfterRequestBody(t *testing.T) {
	release := make(chan struct{})
	canceled := make(chan error, 1)
	done := make(chan struct{})
	server, results, requests := startReceivePackHTTPServer(t, startSmartHTTPServer(t, postReceiveMock(release, canceled, done)))

	resp, err := server.Client().Post(server.URL+"/test-repo.git/git-receive-pack", "application/x-git-receive-pack-request", strings.NewReader("0000"))
	require.NoError(t, err)
	require.Equal(t, http.StatusOK, resp.StatusCode)

	report := make([]byte, len(reportStatus))
	_, err = io.ReadFull(resp.Body, report)
	require.NoError(t, err)
	require.Equal(t, reportStatus, string(report))

	// Hang up without reading the rest. net/http on the server side cancels
	// the request context once it notices the closed connection.
	require.NoError(t, resp.Body.Close())

	requestCtx := <-requests
	require.Eventually(t, func() bool { return requestCtx.Err() != nil }, 5*time.Second, 10*time.Millisecond,
		"the server should notice the client disconnect")

	select {
	case err := <-canceled:
		t.Fatalf("PostReceivePack was canceled after the client disconnected: %v", err)
	case <-time.After(300 * time.Millisecond):
	}
	close(release)

	select {
	case <-done:
	case err := <-canceled:
		t.Fatalf("PostReceivePack was canceled: %v", err)
	case <-time.After(5 * time.Second):
		t.Fatal("PostReceivePack did not finish")
	}

	require.NoError(t, (<-results).err)
}

// A client that aborts while still uploading must still abort the push.
func TestHandleReceivePack_ClientDisconnectDuringRequestBody(t *testing.T) {
	canceled := make(chan error, 1)
	received := make(chan struct{})
	addr := startSmartHTTPServer(t, &mockReceivePackServer{
		receivePackFunc: func(stream gitalypb.SmartHTTPService_PostReceivePackServer) error {
			first := true
			for {
				_, err := stream.Recv()
				if err != nil {
					canceled <- err
					return err
				}
				if first {
					close(received)
					first = false
				}
			}
		},
	})
	server, results, _ := startReceivePackHTTPServer(t, addr)

	pr, pw := io.Pipe()
	t.Cleanup(func() { pw.Close() })
	go func() { _, _ = pw.Write([]byte("0000PACK")) }()

	ctx, cancel := context.WithCancel(context.Background())
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, server.URL+"/test-repo.git/git-receive-pack", pr)
	require.NoError(t, err)
	req.Header.Set("Content-Type", "application/x-git-receive-pack-request")

	clientDone := make(chan struct{})
	go func() {
		defer close(clientDone)
		if resp, err := server.Client().Do(req); err == nil {
			resp.Body.Close()
		}
	}()

	select {
	case <-received:
	case <-time.After(5 * time.Second):
		t.Fatal("Gitaly mock did not receive the start of the request")
	}
	// The client goes away: its request is canceled and its body ends
	// abruptly, as when a real connection drops.
	cancel()
	pw.CloseWithError(errors.New("client aborted"))
	select {
	case <-clientDone:
	case <-time.After(5 * time.Second):
		t.Fatal("client request did not return after cancellation")
	}

	select {
	case err := <-canceled:
		require.Error(t, err)
	case <-time.After(5 * time.Second):
		t.Fatal("PostReceivePack was not canceled after the client aborted its upload")
	}
	require.Error(t, (<-results).err)
}

// After the client has gone, the push may only run for
// detachedReceivePackTimeout.
func TestHandleReceivePack_DetachedTimeout(t *testing.T) {
	defer func(old time.Duration) { detachedReceivePackTimeout = old }(detachedReceivePackTimeout)
	detachedReceivePackTimeout = 200 * time.Millisecond

	release := make(chan struct{})
	t.Cleanup(func() { close(release) })
	canceled := make(chan error, 1)
	server, results, _ := startReceivePackHTTPServer(t, startSmartHTTPServer(t, postReceiveMock(release, canceled, make(chan struct{}))))

	resp, err := server.Client().Post(server.URL+"/test-repo.git/git-receive-pack", "application/x-git-receive-pack-request", strings.NewReader("0000"))
	require.NoError(t, err)
	_, err = io.ReadFull(resp.Body, make([]byte, len(reportStatus)))
	require.NoError(t, err)
	require.NoError(t, resp.Body.Close())

	select {
	case err := <-canceled:
		require.ErrorIs(t, err, context.Canceled)
	case <-time.After(5 * time.Second):
		t.Fatal("PostReceivePack was not canceled after detachedReceivePackTimeout")
	}
	require.Error(t, (<-results).err)
}
