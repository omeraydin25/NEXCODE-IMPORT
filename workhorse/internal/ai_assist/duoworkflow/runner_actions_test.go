package duoworkflow

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http/httptest"
	"sync"
	"testing"
	"time"

	"github.com/stretchr/testify/require"
	pb "gitlab.com/gitlab-org/modelops/applied-ml/code-suggestions/ai-assist/clients/gopb/contract"
	"google.golang.org/grpc/codes"
	"google.golang.org/grpc/status"
)

// chanWorkflowStream hands out the actions sent on recv, and ends the stream
// with io.EOF once recv is closed.
type chanWorkflowStream struct {
	recv    chan *pb.Action
	sent    chan *pb.ClientEvent
	sendErr error
	recvErr error
}

func newChanWorkflowStream() *chanWorkflowStream {
	return &chanWorkflowStream{
		recv: make(chan *pb.Action),
		sent: make(chan *pb.ClientEvent, 100),
	}
}

func (s *chanWorkflowStream) Send(event *pb.ClientEvent) error {
	if s.sendErr != nil {
		return s.sendErr
	}
	s.sent <- event
	return nil
}

func (s *chanWorkflowStream) Recv() (*pb.Action, error) {
	action, ok := <-s.recv
	if !ok {
		if s.recvErr != nil {
			return nil, s.recvErr
		}
		return nil, io.EOF
	}
	return action, nil
}

func (s *chanWorkflowStream) CloseSend() error { return nil }

// funcMcpManager knows every tool and runs callTool for each call.
type funcMcpManager struct {
	callTool func(context.Context, *pb.Action) (*pb.ClientEvent, error)
}

func (m *funcMcpManager) HasTool(name string) bool   { return name != "client_tool" }
func (m *funcMcpManager) Tools() []*pb.McpTool       { return nil }
func (m *funcMcpManager) PreApprovedTools() []string { return nil }
func (m *funcMcpManager) Close() error               { return nil }
func (m *funcMcpManager) CallTool(ctx context.Context, action *pb.Action) (*pb.ClientEvent, error) {
	return m.callTool(ctx, action)
}

// recordingTransport records the actions written to the client. Its client
// sends nothing and needs no keepalive.
type recordingTransport struct {
	clientTransport
	written   chan *pb.Action
	closed    chan struct{}
	closeOnce sync.Once
}

func (t *recordingTransport) Start() error                     { return nil }
func (t *recordingTransport) KeepaliveInterval() time.Duration { return 0 }

func (t *recordingTransport) ReadClientEvent() (*pb.ClientEvent, error) {
	<-t.closed
	return nil, io.ErrClosedPipe
}

func (t *recordingTransport) ReadError(error) (string, bool) { return "", false }

func (t *recordingTransport) WriteAction(_ context.Context, action *pb.Action) error {
	t.written <- action
	return nil
}

func (t *recordingTransport) Close() error {
	t.closeOnce.Do(func() { close(t.closed) })
	return nil
}

func mcpAction(requestID, name string) *pb.Action {
	return &pb.Action{
		RequestID: requestID,
		Action:    &pb.Action_RunMCPTool{RunMCPTool: &pb.RunMCPTool{Name: name, Args: "{}"}},
	}
}

func clientAction(requestID string) *pb.Action {
	return &pb.Action{
		RequestID: requestID,
		Action:    &pb.Action_RunCommand{RunCommand: &pb.RunCommandAction{Program: "ls"}},
	}
}

func mcpResponse(action *pb.Action) *pb.ClientEvent {
	return &pb.ClientEvent{
		Response: &pb.ClientEvent_ActionResponse{
			ActionResponse: &pb.ActionResponse{
				RequestID: action.RequestID,
				ResponseType: &pb.ActionResponse_PlainTextResponse{
					PlainTextResponse: &pb.PlainTextResponse{Response: "ok"},
				},
			},
		},
	}
}

type actionTestRunner struct {
	*runner
	wf        *chanWorkflowStream
	transport *recordingTransport
	// errCh receives what Execute returns.
	errCh chan error
}

// startActionTestRunner executes a runner allowed size concurrent actions.
func startActionTestRunner(t *testing.T, size int, callTool func(context.Context, *pb.Action) (*pb.ClientEvent, error)) *actionTestRunner {
	t.Helper()

	wf := newChanWorkflowStream()
	transport := &recordingTransport{
		written: make(chan *pb.Action, 100),
		closed:  make(chan struct{}),
	}

	r := &runner{
		session:              newSession(httptest.NewRequest("GET", "/duo", nil)),
		client:               transport,
		lease:                newWorkflowLease(nil),
		streamManager:        newTestStreamManager(t, wf),
		mcpManager:           &funcMcpManager{callTool: callTool},
		maxConcurrentActions: size,
	}

	errCh := make(chan error, 1)
	go func() { errCh <- r.Execute(r.session.Context()) }()

	return &actionTestRunner{runner: r, wf: wf, transport: transport, errCh: errCh}
}

func receive[T any](t *testing.T, ch <-chan T) T {
	t.Helper()

	select {
	case v := <-ch:
		return v
	case <-time.After(5 * time.Second):
		t.Fatal("timed out waiting")
		var zero T
		return zero
	}
}

func requireNothingOn[T any](t *testing.T, ch <-chan T, msg string) {
	t.Helper()

	select {
	case <-ch:
		t.Fatal(msg)
	case <-time.After(50 * time.Millisecond):
	}
}

func TestRunner_handleAgentMessages_runsWorkhorseActionsConcurrently(t *testing.T) {
	const parallel = 3

	var started sync.WaitGroup
	started.Add(parallel)
	release := make(chan struct{})

	tr := startActionTestRunner(t, parallel, func(_ context.Context, action *pb.Action) (*pb.ClientEvent, error) {
		started.Done()
		<-release
		return mcpResponse(action), nil
	})

	tr.wf.recv <- mcpAction("mcp-1", "gitlab_search")
	tr.wf.recv <- clientAction("client-1")
	tr.wf.recv <- mcpAction("mcp-2", "gitlab_search")
	tr.wf.recv <- mcpAction("local", "client_tool")
	tr.wf.recv <- mcpAction("mcp-3", "gitlab_search")
	tr.wf.recv <- clientAction("client-2")

	allStarted := make(chan struct{})
	go func() {
		started.Wait()
		close(allStarted)
	}()
	receive(t, allStarted)
	require.NotNil(t, tr.actions)

	// While every MCP call is still in flight, client-bound actions, including
	// MCP tools workhorse doesn't know, reach the client in receive order.
	require.Equal(t, "client-1", receive(t, tr.transport.written).RequestID)
	require.Equal(t, "local", receive(t, tr.transport.written).RequestID)
	require.Equal(t, "client-2", receive(t, tr.transport.written).RequestID)
	requireNothingOn(t, tr.wf.sent, "no MCP call has completed yet")

	close(release)

	var answered []string
	for range parallel {
		answered = append(answered, receive(t, tr.wf.sent).GetActionResponse().RequestID)
	}
	require.ElementsMatch(t, []string{"mcp-1", "mcp-2", "mcp-3"}, answered)

	close(tr.wf.recv)
	require.NoError(t, receive(t, tr.errCh))
	require.NoError(t, tr.Close())
}

func TestRunner_handleAgentMessages_runsActionsInOrderWithoutPool(t *testing.T) {
	for _, size := range []int{0, 1} {
		t.Run(fmt.Sprintf("size %d", size), func(t *testing.T) {
			release := make(chan struct{})
			tr := startActionTestRunner(t, size, func(_ context.Context, action *pb.Action) (*pb.ClientEvent, error) {
				<-release
				return mcpResponse(action), nil
			})
			tr.wf.recv <- mcpAction("mcp-1", "gitlab_search")
			require.Nil(t, tr.actions)
			go func() { tr.wf.recv <- clientAction("client-1") }()

			requireNothingOn(t, tr.transport.written, "the client action must wait for the MCP call before it")

			close(release)
			require.Equal(t, "mcp-1", receive(t, tr.wf.sent).GetActionResponse().RequestID)
			require.Equal(t, "client-1", receive(t, tr.transport.written).RequestID)

			close(tr.wf.recv)
			require.NoError(t, receive(t, tr.errCh))
			require.NoError(t, tr.Close())
		})
	}
}

func TestRunner_handleAgentMessages_answersPanickingActionWithError(t *testing.T) {
	for _, size := range []int{1, 2} {
		t.Run(fmt.Sprintf("size %d", size), func(t *testing.T) {
			tr := startActionTestRunner(t, size, func(_ context.Context, action *pb.Action) (*pb.ClientEvent, error) {
				if action.RequestID == "boom" {
					panic("unexpected nil")
				}
				return mcpResponse(action), nil
			})

			tr.wf.recv <- mcpAction("boom", "gitlab_search")
			tr.wf.recv <- mcpAction("fine", "gitlab_search")

			responses := map[string]*pb.ActionResponse{}
			for range 2 {
				response := receive(t, tr.wf.sent).GetActionResponse()
				responses[response.RequestID] = response
			}

			require.Equal(t, errActionPanicked.Error(), responses["boom"].GetPlainTextResponse().Error)
			require.Equal(t, "ok", responses["fine"].GetPlainTextResponse().Response)

			close(tr.wf.recv)
			require.NoError(t, receive(t, tr.errCh), "a panic in one action must not end the run")
			require.NoError(t, tr.Close())
		})
	}
}

func TestRunner_handleAgentMessages_endsRunWhenResponseCannotBeSent(t *testing.T) {
	tr := startActionTestRunner(t, 2, func(_ context.Context, action *pb.Action) (*pb.ClientEvent, error) {
		return mcpResponse(action), nil
	})
	tr.wf.sendErr = errors.New("stream closed")

	tr.wf.recv <- mcpAction("mcp-1", "gitlab_search")

	require.ErrorContains(t, receive(t, tr.errCh), "stream closed")

	close(tr.wf.recv)
	require.NoError(t, tr.Close())
}

func TestRunner_Close_cancelsActionsInFlight(t *testing.T) {
	started := make(chan struct{})
	canceled := make(chan error, 1)

	tr := startActionTestRunner(t, 2, func(ctx context.Context, action *pb.Action) (*pb.ClientEvent, error) {
		close(started)
		<-ctx.Done()
		canceled <- context.Cause(ctx)
		return mcpResponse(action), nil
	})

	tr.wf.recv <- mcpAction("mcp-1", "gitlab_search")
	receive(t, started)

	close(tr.wf.recv)
	require.NoError(t, receive(t, tr.errCh))

	require.NoError(t, tr.Close())

	select {
	case err := <-canceled:
		require.ErrorIs(t, err, errActionPoolClosed)
	default:
		t.Fatal("Close must return only once the action in flight has returned")
	}
}

func TestStreamManager_HandleCloudServiceTracking_concurrentCalls(t *testing.T) {
	const calls = 5

	cloudStream := &mockSelfHostedWorkflowStream{}
	for i := range calls {
		cloudStream.recvActions = append(cloudStream.recvActions, &pb.TrackSelfHostedAction{RequestID: fmt.Sprint(i)})
	}

	wf := &mockWorkflowStream{}
	sm := newTestStreamManager(t, wf)
	sm.cloudServiceStream = cloudStream

	errs := make([]error, calls)

	var wg sync.WaitGroup
	for i := range calls {
		wg.Go(func() {
			action := &pb.Action{
				RequestID: fmt.Sprint(i),
				Action: &pb.Action_TrackLlmCallForSelfHosted{
					TrackLlmCallForSelfHosted: &pb.TrackLlmCallForSelfHosted{WorkflowID: "wf"},
				},
			}
			errs[i] = sm.HandleCloudServiceTracking(context.Background(), action)
		})
	}
	wg.Wait()

	require.NoError(t, errors.Join(errs...))

	require.Len(t, cloudStream.getSendEvents(), calls)
	require.Len(t, wf.getSendEvents(), calls)
}

func TestStreamManager_HandleCloudServiceTracking_hungCloudService(t *testing.T) {
	trackAction := &pb.Action{
		RequestID: "track-1",
		Action: &pb.Action_TrackLlmCallForSelfHosted{
			TrackLlmCallForSelfHosted: &pb.TrackLlmCallForSelfHosted{WorkflowID: "wf"},
		},
	}

	tests := []struct {
		name    string
		ctx     func() context.Context
		timeout time.Duration
		wantErr error
	}{
		{name: "times out", ctx: context.Background, timeout: 10 * time.Millisecond, wantErr: errCloudServiceTrackingTimedOut},
		{
			name: "stops when the action is canceled",
			ctx: func() context.Context {
				ctx, cancel := context.WithCancel(context.Background())
				cancel()
				return ctx
			},
			timeout: time.Hour,
			wantErr: context.Canceled,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			cloudStream := &mockSelfHostedWorkflowStream{blockCh: make(chan bool)}
			t.Cleanup(func() { close(cloudStream.blockCh) })

			wf := &mockWorkflowStream{}
			sm := newTestStreamManager(t, wf)
			sm.cloudServiceStream = cloudStream
			sm.cloudServiceTimeout = tt.timeout

			require.ErrorIs(t, sm.HandleCloudServiceTracking(tt.ctx(), trackAction), tt.wantErr)
			require.Empty(t, wf.getSendEvents(), "an untracked LLM call must not be acknowledged")

			// The receive is still pending, so the stream is not used again.
			require.ErrorIs(t, sm.HandleCloudServiceTracking(context.Background(), trackAction), tt.wantErr)
			require.LessOrEqual(t, len(cloudStream.getSendEvents()), 1)
		})
	}
}

type panickingSelfHostedWorkflowStream struct {
	mockSelfHostedWorkflowStream
}

func (*panickingSelfHostedWorkflowStream) Send(*pb.TrackSelfHostedClientEvent) error {
	panic("boom")
}

func TestStreamManager_HandleCloudServiceTracking_panic(t *testing.T) {
	sm := newTestStreamManager(t, &mockWorkflowStream{})
	sm.cloudServiceStream = &panickingSelfHostedWorkflowStream{}

	err := sm.HandleCloudServiceTracking(context.Background(), &pb.Action{
		RequestID: "track-1",
		Action: &pb.Action_TrackLlmCallForSelfHosted{
			TrackLlmCallForSelfHosted: &pb.TrackLlmCallForSelfHosted{WorkflowID: "wf"},
		},
	})
	require.ErrorContains(t, err, "cloud service tracking panicked: boom")
}

type pingTimeoutActionHarness struct {
	runner         *runner
	wf             *chanWorkflowStream
	conn           *mockWebSocketConn
	errCh          chan error
	canceled       chan error
	releaseActions func()
	timeoutClient  func()
	stopAgent      func()
	closeRunner    func() error
}

func startPingTimeoutConcurrentRunner(t *testing.T, parallel int, stopTimeout time.Duration, recvErr error) *pingTimeoutActionHarness {
	t.Helper()

	wf := newChanWorkflowStream()
	wf.recvErr = recvErr

	readBlockCh := make(chan bool)
	conn := &mockWebSocketConn{
		readError: &timeoutError{},
		blockCh:   readBlockCh,
	}
	ws := newWsManager(conn)
	sess := newSession(httptest.NewRequest("GET", "/duo", nil))

	started := make(chan struct{}, parallel)
	canceled := make(chan error, parallel)
	release := make(chan struct{})
	releaseActions := sync.OnceFunc(func() { close(release) })
	timeoutClient := sync.OnceFunc(func() { close(readBlockCh) })
	stopAgent := sync.OnceFunc(func() { close(wf.recv) })

	r := &runner{
		session:       sess,
		client:        &boundTransport{clientTransport: &noKeepaliveTransport{wsManager: ws}},
		lease:         newWorkflowLease(nil),
		streamManager: newTestStreamManager(t, wf),
		mcpManager: &funcMcpManager{
			callTool: func(ctx context.Context, action *pb.Action) (*pb.ClientEvent, error) {
				started <- struct{}{}
				<-ctx.Done()
				canceled <- context.Cause(ctx)
				<-release
				return mcpResponse(action), nil
			},
		},
		maxConcurrentActions: parallel,
		stopWorkflowTimeout:  stopTimeout,
		stop:                 stopCoordinator{acked: make(chan struct{})},
	}

	errCh := make(chan error, 1)
	executeDone := make(chan struct{})
	closeRunner := sync.OnceValue(r.Close)
	t.Cleanup(func() {
		defer sess.Close()
		// Release every test gate even if an assertion aborts while Close waits.
		releaseActions()
		stopAgent()
		timeoutClient()
		receive(t, executeDone)
		closeErr := make(chan error, 1)
		go func() { closeErr <- closeRunner() }()
		require.NoError(t, receive(t, closeErr))
	})
	go func() {
		errCh <- r.Execute(sess.Context())
		close(executeDone)
	}()

	for i := range parallel {
		select {
		case wf.recv <- mcpAction(fmt.Sprintf("mcp-%d", i+1), "gitlab_search"):
		case <-time.After(5 * time.Second):
			t.Fatal("timed out submitting action")
		}
	}
	for range parallel {
		receive(t, started)
	}
	require.NotNil(t, r.actions)

	return &pingTimeoutActionHarness{
		runner:         r,
		wf:             wf,
		conn:           conn,
		errCh:          errCh,
		canceled:       canceled,
		releaseActions: releaseActions,
		timeoutClient:  timeoutClient,
		stopAgent:      stopAgent,
		closeRunner:    closeRunner,
	}
}

func requireInFlightActionsCanceled(t *testing.T, canceled <-chan error, parallel int) {
	t.Helper()

	for range parallel {
		require.ErrorIs(t, receive(t, canceled), errActionPoolClosed)
	}
}

func TestRunner_Execute_PingTimeoutWithConcurrentActions(t *testing.T) {
	t.Run("cancels and waits for in-flight actions and stops workflow", func(t *testing.T) {
		const parallel = 2
		h := startPingTimeoutConcurrentRunner(t, parallel, 2*time.Second, status.Error(codes.Unavailable, "workflow stopped"))

		h.timeoutClient()

		stopEvent := receive(t, h.wf.sent).GetStopWorkflow()
		require.NotNil(t, stopEvent)
		require.Equal(t, reasonPongTimeout, stopEvent.Reason)
		require.Equal(t, teardownClientPongTimeout, h.runner.teardown.load())

		h.stopAgent()
		require.NoError(t, receive(t, h.errCh))
		closeErr := make(chan error, 1)
		go func() { closeErr <- h.closeRunner() }()

		requireInFlightActionsCanceled(t, h.canceled, parallel)
		requireNothingOn(t, closeErr, "Close must wait for in-flight actions to return")
		h.releaseActions()
		require.NoError(t, receive(t, closeErr))
		require.Equal(t, 1, h.conn.closeCalls)
	})

	t.Run("stop times out and Close cancels in-flight actions", func(t *testing.T) {
		const parallel = 2
		h := startPingTimeoutConcurrentRunner(t, parallel, 50*time.Millisecond, nil)
		h.releaseActions()

		select {
		case h.wf.recv <- mcpAction("mcp-queued", "gitlab_search"):
		case <-time.After(5 * time.Second):
			t.Fatal("timed out submitting queued action")
		}
		h.timeoutClient()

		stopEvent := receive(t, h.wf.sent).GetStopWorkflow()
		require.NotNil(t, stopEvent)
		require.Equal(t, reasonPongTimeout, stopEvent.Reason)
		require.Equal(t, teardownClientPongTimeout, h.runner.teardown.load())

		require.ErrorIs(t, receive(t, h.errCh), errStopTimedOut)
		closeErr := make(chan error, 1)
		go func() { closeErr <- h.closeRunner() }()
		require.NoError(t, receive(t, closeErr))

		requireInFlightActionsCanceled(t, h.canceled, parallel)
		require.Equal(t, 1, h.conn.closeCalls)
	})
}
