package duoworkflow

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/gorilla/websocket"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
	"gitlab.com/gitlab-org/labkit/v2/fields"
	pb "gitlab.com/gitlab-org/modelops/applied-ml/code-suggestions/ai-assist/clients/gopb/contract"

	"gitlab.com/gitlab-org/gitlab/workhorse/internal/api"
	"gitlab.com/gitlab-org/gitlab/workhorse/internal/log"
)

func timeoutClosePayload() []byte {
	return websocket.FormatCloseMessage(websocket.CloseGoingAway, "client ping timeout")
}

func requireTimeoutCloseAttempt(t *testing.T, conn *mockWebSocketConn, before, after time.Time) {
	t.Helper()

	var closes []writeControlCall
	for _, call := range conn.getWriteControls() {
		if call.msgType == websocket.CloseMessage {
			closes = append(closes, call)
		}
	}
	require.Len(t, closes, 1, "expected exactly one close frame attempt")
	require.Equal(t, timeoutClosePayload(), closes[0].data)
	assert.False(t, closes[0].deadline.Before(before.Add(time.Second)))
	assert.False(t, closes[0].deadline.After(after.Add(time.Second+50*time.Millisecond)))
}

func TestWsManager_ReadClientEvent_pingTimeoutSendsCloseFrame(t *testing.T) {
	t.Run("read timeout does not write 1001; the runner close does", func(t *testing.T) {
		readErr := &timeoutError{}
		conn := &mockWebSocketConn{readError: readErr}
		ws := newWsManager(conn)

		_, err := ws.ReadClientEvent()

		require.ErrorIs(t, err, readErr)
		assert.True(t, ws.closed.Load())
		require.Empty(t, conn.getWriteControls())

		reason, ok := ws.ReadError(err)
		require.True(t, ok)
		assert.Equal(t, reasonPongTimeout, reason)

		before := time.Now()
		require.NoError(t, ws.closeForClientPingTimeout())
		after := time.Now()
		requireTimeoutCloseAttempt(t, conn, before, after)
	})

	t.Run("a failed close write does not hide the read timeout", func(t *testing.T) {
		readErr := &timeoutError{}
		closeErr := errors.New("write timeout")
		conn := &mockWebSocketConn{readError: readErr, writeControlError: closeErr}
		ws := newWsManager(conn)

		_, err := ws.ReadClientEvent()
		require.ErrorIs(t, err, readErr)
		reason, ok := ws.ReadError(err)
		require.True(t, ok)
		assert.Equal(t, reasonPongTimeout, reason)

		before := time.Now()
		closeWriteErr := ws.closeForClientPingTimeout()
		after := time.Now()

		require.ErrorContains(t, closeWriteErr, "timeout close attempt failed")
		require.ErrorContains(t, closeWriteErr, closeErr.Error())
		assert.True(t, ws.closed.Load())
		requireTimeoutCloseAttempt(t, conn, before, after)
	})

	t.Run("Close after a successful timeout close sends no second frame", func(t *testing.T) {
		conn := &mockWebSocketConn{readError: &timeoutError{}}
		ws := newWsManager(conn)

		_, err := ws.ReadClientEvent()
		require.Error(t, err)
		require.NoError(t, ws.closeForClientPingTimeout())
		require.NoError(t, ws.Close())

		assert.Equal(t, 1, conn.closeCalls)
		require.Len(t, conn.getWriteControls(), 1)
		assert.Equal(t, timeoutClosePayload(), conn.getWriteControls()[0].data)
	})

	t.Run("Close after a failed timeout close still releases the socket", func(t *testing.T) {
		conn := &mockWebSocketConn{readError: &timeoutError{}, writeControlError: errors.New("peer gone")}
		ws := newWsManager(conn)

		_, err := ws.ReadClientEvent()
		require.Error(t, err)
		require.Error(t, ws.closeForClientPingTimeout())
		require.NoError(t, ws.Close())

		assert.True(t, ws.closed.Load())
		assert.Equal(t, 1, conn.closeCalls)
		require.Len(t, conn.getWriteControls(), 1)
	})
}

func TestWsManager_ReadClientEvent_nonTimeoutDoesNotSendTimeoutClose(t *testing.T) {
	tests := []struct {
		name      string
		conn      *mockWebSocketConn
		wantErr   string
		wantExact error
		closed    bool
	}{
		{
			name:      "ordinary read failure",
			conn:      &mockWebSocketConn{readError: errors.New("connection reset")},
			wantExact: errors.New("connection reset"),
			closed:    true,
		},
		{
			name:      "peer going away",
			conn:      &mockWebSocketConn{readError: &websocket.CloseError{Code: websocket.CloseGoingAway}},
			wantExact: &websocket.CloseError{Code: websocket.CloseGoingAway},
			closed:    true,
		},
		{
			name:    "decode failure",
			conn:    &mockWebSocketConn{readMessages: [][]byte{[]byte("invalid json")}},
			wantErr: "failed to unmarshal WS message",
			closed:  false,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			ws := newWsManager(tt.conn)
			_, err := ws.ReadClientEvent()
			if tt.wantExact != nil {
				require.EqualError(t, err, tt.wantExact.Error())
			} else {
				require.ErrorContains(t, err, tt.wantErr)
			}
			assert.Equal(t, tt.closed, ws.closed.Load())
			assert.Empty(t, tt.conn.getWriteControls())
		})
	}
}

func TestWsManager_secondsSinceLastClientFrame(t *testing.T) {
	t.Run("without a data frame the age is measured from construction", func(t *testing.T) {
		ws := newWsManager(&mockWebSocketConn{})
		ws.createdAt = time.Now().Add(-time.Hour)

		age, ok := ws.secondsSinceLastClientFrame()
		require.True(t, ok)
		assert.GreaterOrEqual(t, age, time.Hour.Seconds())
	})

	t.Run("a successful data read resets the age, including a decode failure", func(t *testing.T) {
		conn := &mockWebSocketConn{readMessages: [][]byte{[]byte("invalid json")}}
		ws := newWsManager(conn)
		ws.createdAt = time.Now().Add(-time.Hour)

		before := time.Now()
		_, err := ws.ReadClientEvent()
		after := time.Now()
		require.ErrorContains(t, err, "failed to unmarshal WS message")

		ns := ws.lastClientFrame.Load()
		require.NotZero(t, ns)
		ts := time.Unix(0, ns)
		assert.False(t, ts.Before(before))
		assert.False(t, ts.After(after))
	})

	t.Run("age is computed from the stored timestamp", func(t *testing.T) {
		ws := newWsManager(&mockWebSocketConn{})
		ws.lastClientFrame.Store(time.Now().Add(-2 * time.Second).UnixNano())
		stored := time.Unix(0, ws.lastClientFrame.Load())

		before := time.Now()
		age, ok := ws.secondsSinceLastClientFrame()
		after := time.Now()
		require.True(t, ok)
		assert.GreaterOrEqual(t, age, before.Sub(stored).Seconds())
		assert.LessOrEqual(t, age, after.Sub(stored).Seconds())
	})
}

func TestWsManager_ReadClientEvent_timeoutCloseOnRealConn(t *testing.T) {
	serverCh := make(chan *websocket.Conn, 1)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		upgrader := websocket.Upgrader{CheckOrigin: func(*http.Request) bool { return true }}
		conn, err := upgrader.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		serverCh <- conn
	}))
	defer srv.Close()

	client, resp, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(srv.URL, "http"), nil)
	if resp != nil {
		_ = resp.Body.Close()
	}
	require.NoError(t, err)
	defer client.Close()

	server := <-serverCh
	defer server.Close()

	ws := newWsManager(server)
	require.NoError(t, ws.Start())
	require.NoError(t, server.SetReadDeadline(time.Now().Add(50*time.Millisecond)))

	got := make(chan error, 1)
	go func() {
		for {
			if _, _, readErr := client.ReadMessage(); readErr != nil {
				got <- readErr
				return
			}
		}
	}()

	_, err = ws.ReadClientEvent()
	require.Error(t, err)
	var netErr net.Error
	require.True(t, errors.As(err, &netErr) && netErr.Timeout())
	assert.True(t, ws.closed.Load())
	require.NoError(t, ws.closeForClientPingTimeout())

	var closeErr *websocket.CloseError
	require.Eventually(t, func() bool {
		select {
		case err := <-got:
			return errors.As(err, &closeErr)
		default:
			return false
		}
	}, 2*time.Second, 10*time.Millisecond)
	require.Equal(t, websocket.CloseGoingAway, closeErr.Code)
	require.Equal(t, "client ping timeout", closeErr.Text)
}

func TestRunner_Execute_pongTimeoutAttemptsCloseAndLogsTeardown(t *testing.T) {
	hook := newLogHook(t)
	blockCh := make(chan bool)
	conn := &mockWebSocketConn{readError: &timeoutError{}}
	mockWf := &mockWorkflowStream{
		recvError: io.EOF,
		blockCh:   blockCh,
	}
	req := httptest.NewRequest("GET", "/duo", nil)
	stopAcked := make(chan struct{})
	sess := newSession(req)
	r := &runner{
		client:  newWsManager(conn),
		session: sess,
		streamManager: &streamManager{
			wf:      mockWf,
			session: sess,
		},
		stop: stopCoordinator{acked: stopAcked},
	}

	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)

	errCh := make(chan error, 1)
	go func() { errCh <- r.Execute(ctx) }()

	require.Eventually(t, func() bool {
		return len(mockWf.getSendEvents()) == 1
	}, 2*time.Second, 50*time.Millisecond)

	require.True(t, wsClientOf(t, r).closed.Load())

	stopEntries := entriesWithPrefix(hook, "stopWorkflow: sending stop workflow request...")
	require.Len(t, stopEntries, 1)
	assert.Equal(t, teardownClientPongTimeout.String(), stopEntries[0].Data["teardown_reason"])
	_, hasAge := stopEntries[0].Data["seconds_since_last_client_frame"]
	assert.True(t, hasAge)
	require.Contains(t, stopEntries[0].Data["close_error"], "i/o timeout")

	r.stop.acknowledge()
	blockCh <- true
	require.NoError(t, <-errCh)
	requireTimeoutCloseAttempt(t, conn, time.Now().Add(-2*time.Second), time.Now())

	stopEvent := mockWf.getSendEvents()[0].GetStopWorkflow()
	require.NotNil(t, stopEvent)
	require.Equal(t, reasonPongTimeout, stopEvent.Reason)

	require.NoError(t, r.logClose("client transport", r.client.Close()))
	closedEntries := entriesWithPrefix(hook, "closed")
	var clientClosed int
	for _, entry := range closedEntries {
		if entry.Data["connection_type"] == "client transport" {
			clientClosed++
			assert.Equal(t, teardownClientPongTimeout.String(), entry.Data["teardown_reason"])
			_, hasAge := entry.Data["seconds_since_last_client_frame"]
			assert.True(t, hasAge)
		}
	}
	require.Equal(t, 1, clientClosed)
}

func TestRunner_Execute_pongTimeoutCloseWriteFailureStillStops(t *testing.T) {
	hook := newLogHook(t)
	blockCh := make(chan bool)
	closeWriteErr := errors.New("peer gone")
	conn := &mockWebSocketConn{readError: &timeoutError{}, writeControlError: closeWriteErr}
	mockWf := &mockWorkflowStream{
		recvError: io.EOF,
		blockCh:   blockCh,
	}
	req := httptest.NewRequest("GET", "/duo", nil)
	stopAcked := make(chan struct{})
	sess := newSession(req)
	r := &runner{
		client:  newWsManager(conn),
		session: sess,
		streamManager: &streamManager{
			wf:      mockWf,
			session: sess,
		},
		stop: stopCoordinator{acked: stopAcked},
	}

	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)

	errCh := make(chan error, 1)
	go func() { errCh <- r.Execute(ctx) }()

	require.Eventually(t, func() bool {
		return len(mockWf.getSendEvents()) == 1
	}, 2*time.Second, 50*time.Millisecond)

	require.True(t, wsClientOf(t, r).closed.Load())

	stopEntries := entriesWithPrefix(hook, "stopWorkflow: sending stop workflow request...")
	require.Len(t, stopEntries, 1)
	assert.Equal(t, teardownClientPongTimeout.String(), stopEntries[0].Data["teardown_reason"])
	_, hasAge := stopEntries[0].Data["seconds_since_last_client_frame"]
	assert.True(t, hasAge)
	require.Contains(t, stopEntries[0].Data["close_error"], "i/o timeout")

	r.stop.acknowledge()
	blockCh <- true
	require.NoError(t, <-errCh)
	requireTimeoutCloseAttempt(t, conn, time.Now().Add(-2*time.Second), time.Now())

	stopEvent := mockWf.getSendEvents()[0].GetStopWorkflow()
	require.NotNil(t, stopEvent)
	require.Equal(t, reasonPongTimeout, stopEvent.Reason)
}

func TestRunner_teardownLogFieldsWithoutWebSocketClient(t *testing.T) {
	r := &runner{client: &ndjsonTransport{}}
	logFields := r.teardownLogFields(log.Fields{fields.DurationS: 0.01})

	assert.Equal(t, teardownUnsolicited.String(), logFields["teardown_reason"])
	assert.InDelta(t, 0.01, logFields[fields.DurationS], 0.000001)
	_, ok := logFields["seconds_since_last_client_frame"]
	assert.False(t, ok, "non-WebSocket transports should omit the frame-age field")
}

func TestRunner_logCloseFailedIncludesTeardownFields(t *testing.T) {
	hook := newLogHook(t)
	conn := &mockWebSocketConn{closeError: errors.New("close failed")}
	ws := newWsManager(conn)
	ws.closed.Store(true)
	r := &runner{
		client:  ws,
		session: newSession(httptest.NewRequest("GET", "/duo", nil)),
	}
	r.teardown.record(teardownClientPongTimeout)

	err := r.logClose("client transport", r.client.Close())
	require.EqualError(t, err, "failed to close connection: close failed")

	entries := entriesWithPrefix(hook, "failed to close")
	require.Len(t, entries, 1)
	assert.Equal(t, teardownClientPongTimeout.String(), entries[0].Data["teardown_reason"])
	assert.Equal(t, "client transport", entries[0].Data["connection_type"])
	require.Contains(t, fmt.Sprint(entries[0].Data["error"]), "close failed")
	_, hasAge := entries[0].Data["seconds_since_last_client_frame"]
	assert.True(t, hasAge)
}

func TestHandler_errorExecutingWorkflowLogsTeardownFields(t *testing.T) {
	hook := newLogHook(t)
	// Start fails before reader goroutines launch, so Execute cannot return
	// a nil EOF from the workflow stream instead of this error.
	conn := &mockWebSocketConn{setDeadlineError: errors.New("deadline failed")}
	sm := newTestStreamManager(t, &mockWorkflowStream{recvError: io.EOF})
	ws := newWsManager(conn)
	r := &runner{
		client:        &boundTransport{clientTransport: ws},
		session:       sm.session,
		streamManager: sm,
		mcpManager:    &mockMcpManager{},
	}
	h := &Handler{}
	req := httptest.NewRequest("GET", "/duo", nil)

	h.registerAndExecuteRunner(req, transportWebSocket, r, func(error) {})

	entries := entriesWithPrefix(hook, "error executing workflow")
	require.Len(t, entries, 1)
	assert.Equal(t, teardownUnsolicited.String(), entries[0].Data["teardown_reason"])
	require.Contains(t, fmt.Sprint(entries[0].Data["error"]), "deadline failed")
	_, hasAge := entries[0].Data["seconds_since_last_client_frame"]
	assert.True(t, hasAge, "boundTransport must forward frame age from the underlying wsManager")
	_, hasDuration := entries[0].Data["duration_ms"]
	assert.True(t, hasDuration)
}

// lockOrderConn is the server socket. A ping-timeout close runs onClose
// before the frame is written, which is before the client can observe it.
type lockOrderConn struct {
	*websocket.Conn
	onClose func()
}

func (c *lockOrderConn) ReadMessage() (int, []byte, error) {
	_ = c.SetReadDeadline(time.Now().Add(50 * time.Millisecond))
	return c.Conn.ReadMessage()
}

func (c *lockOrderConn) WriteControl(messageType int, data []byte, deadline time.Time) error {
	if messageType == websocket.CloseMessage && c.onClose != nil {
		c.onClose()
	}
	return c.Conn.WriteControl(messageType, data, deadline)
}

func TestRunner_Execute_secondLockAcquireSucceedsBeforePingTimeoutClose(t *testing.T) {
	rdb := initRdb(t)
	manager := newWorkflowLockManager(rdb)
	require.NotNil(t, manager)

	ctx := context.Background()
	workflowID := "lock-order-ping-timeout"
	held := newWorkflowLease(manager)
	require.NoError(t, held.acquire(ctx, workflowID, "software_development"))
	second := newWorkflowLease(manager)
	t.Cleanup(func() {
		held.release(context.Background())
		second.release(context.Background())
	})

	serverCh := make(chan *websocket.Conn, 1)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		upgrader := websocket.Upgrader{CheckOrigin: func(*http.Request) bool { return true }}
		conn, err := upgrader.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		serverCh <- conn
	}))
	t.Cleanup(srv.Close)

	client, resp, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(srv.URL, "http"), nil)
	if resp != nil {
		_ = resp.Body.Close()
	}
	require.NoError(t, err)
	t.Cleanup(func() { _ = client.Close() })
	server := <-serverCh
	t.Cleanup(func() { _ = server.Close() })

	var acquireErr error
	var closeAttempted bool
	wrapped := &lockOrderConn{Conn: server, onClose: func() {
		closeAttempted = true
		acquireErr = second.acquire(context.Background(), workflowID, "software_development")
	}}

	saw := make(chan error, 1)
	go func() {
		for {
			if _, _, readErr := client.ReadMessage(); readErr != nil {
				saw <- readErr
				return
			}
		}
	}()

	blockCh := make(chan bool)
	t.Cleanup(func() {
		select {
		case blockCh <- true:
		default:
		}
	})
	mockWf := &mockWorkflowStream{recvError: io.EOF, blockCh: blockCh}
	sess := newSession(httptest.NewRequest("GET", "/duo", nil))
	ws := newWsManager(wrapped)
	r := &runner{
		client:        &boundTransport{clientTransport: ws},
		session:       sess,
		streamManager: &streamManager{wf: mockWf, session: sess},
		lease:         held,
		stop:          stopCoordinator{acked: make(chan struct{})},
	}
	go func() {
		deadline := time.Now().Add(2 * time.Second)
		for time.Now().Before(deadline) {
			if len(mockWf.getSendEvents()) > 0 {
				r.stop.acknowledge()
				return
			}
			time.Sleep(5 * time.Millisecond)
		}
	}()

	require.NoError(t, r.Execute(context.Background()))
	require.True(t, closeAttempted, "ping timeout did not write a 1001 close")
	require.NoError(t, acquireErr, "second lock acquire must succeed before the 1001 is written")

	var closeErr *websocket.CloseError
	require.Eventually(t, func() bool {
		select {
		case readErr := <-saw:
			return errors.As(readErr, &closeErr)
		default:
			return false
		}
	}, 2*time.Second, 10*time.Millisecond)
	require.Equal(t, websocket.CloseGoingAway, closeErr.Code)
	require.Equal(t, closeReasonClientPingTimeout, closeErr.Text)
}

func TestRunner_teardownLogFieldsThroughBoundTransport(t *testing.T) {
	ws := newWsManager(&mockWebSocketConn{})
	r := &runner{client: &boundTransport{clientTransport: ws}}
	fields := r.teardownLogFields(nil)

	assert.Equal(t, teardownUnsolicited.String(), fields["teardown_reason"])
	_, ok := fields["seconds_since_last_client_frame"]
	assert.True(t, ok, "a bound WebSocket client must still expose frame age")
}

type closeAfterStopStream struct {
	mockWorkflowStream
	onStop func()
}

func (s *closeAfterStopStream) Send(event *pb.ClientEvent) error {
	if err := s.mockWorkflowStream.Send(event); err != nil {
		return err
	}
	if event.GetStopWorkflow() != nil && s.onStop != nil {
		s.onStop()
	}
	return nil
}

func TestRunner_Execute_PingTimeoutStopFailureKeepsLeaseUntilClose(t *testing.T) {
	sendErr := errors.New("stop send failed")
	for _, tt := range []struct {
		name          string
		sendErr       error
		wantErr       error
		wantSendCount int
	}{
		{name: "send fails", sendErr: sendErr, wantErr: sendErr},
		{name: "ack times out", wantErr: errStopTimedOut, wantSendCount: 1},
	} {
		t.Run(tt.name, func(t *testing.T) {
			manager := newWorkflowLockManager(initRdb(t))
			ctx := context.Background()
			workflowID := "lock-order-ping-timeout-stop-failure"
			held := newWorkflowLease(manager)
			require.NoError(t, held.acquire(ctx, workflowID, "software_development"))
			second := newWorkflowLease(manager)
			t.Cleanup(func() {
				held.release(ctx)
				second.release(ctx)
			})

			mainClient := createTestClient(t, setupTestServer(t))

			blockCh := make(chan bool)
			wf := &mockWorkflowStream{sendError: tt.sendErr, recvError: io.EOF, blockCh: blockCh}
			conn := &mockWebSocketConn{readError: &timeoutError{}}
			sess := newSession(httptest.NewRequest("GET", "/duo", nil))
			r := &runner{
				client:              &boundTransport{clientTransport: &noKeepaliveTransport{newWsManager(conn)}},
				session:             sess,
				streamManager:       &streamManager{wf: wf, client: mainClient, session: sess},
				mcpManager:          &mockMcpManager{},
				lease:               held,
				stopWorkflowTimeout: 50 * time.Millisecond,
				stop:                stopCoordinator{acked: make(chan struct{})},
			}
			t.Cleanup(func() {
				close(blockCh)
				r.stop.agentDone.Wait()
			})

			require.ErrorIs(t, r.Execute(ctx), tt.wantErr)
			assert.Len(t, wf.getSendEvents(), tt.wantSendCount)
			assert.Empty(t, conn.getWriteControls(), "a failed stop must not write a retryable 1001 close")
			require.ErrorIs(t, second.acquire(ctx, workflowID, "software_development"), errFailedToAcquireLock,
				"the lease must remain held until Close tears down the DWS stream")

			require.NoError(t, r.Close())
			assert.Equal(t, 1, wf.closeSendCalls)
			assert.Equal(t, 1, conn.closeCalls)
			assert.Empty(t, conn.getWriteControls(), "Close must leave the ping timeout as a plain socket close")
			require.NoError(t, second.acquire(ctx, workflowID, "software_development"),
				"Close must release the lease after closing the DWS stream")
		})
	}
}

func TestRunner_Execute_pongTimeoutCloseCompletesBeforeClose(t *testing.T) {
	rdb := initRdb(t)
	manager := newWorkflowLockManager(rdb)
	require.NotNil(t, manager)

	ctx := context.Background()
	workflowID := "lock-order-ping-timeout-close"
	held := newWorkflowLease(manager)
	require.NoError(t, held.acquire(ctx, workflowID, "software_development"))
	second := newWorkflowLease(manager)
	t.Cleanup(func() {
		held.release(context.Background())
		second.release(context.Background())
	})

	serverCh := make(chan *websocket.Conn, 1)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		upgrader := websocket.Upgrader{CheckOrigin: func(*http.Request) bool { return true }}
		conn, err := upgrader.Upgrade(w, r, nil)
		if err != nil {
			return
		}
		serverCh <- conn
	}))
	t.Cleanup(srv.Close)

	client, resp, err := websocket.DefaultDialer.Dial("ws"+strings.TrimPrefix(srv.URL, "http"), nil)
	if resp != nil {
		_ = resp.Body.Close()
	}
	require.NoError(t, err)
	t.Cleanup(func() { _ = client.Close() })
	server := <-serverCh
	t.Cleanup(func() { _ = server.Close() })

	var acquireErr error
	var closeAttempted bool
	wrapped := &lockOrderConn{Conn: server, onClose: func() {
		closeAttempted = true
		acquireErr = second.acquire(context.Background(), workflowID, "software_development")
	}}

	saw := make(chan error, 1)
	go func() {
		for {
			if _, _, readErr := client.ReadMessage(); readErr != nil {
				saw <- readErr
				return
			}
		}
	}()

	grpcSrv := setupTestServer(t)
	mainClient, err := NewClient(&api.DuoWorkflowServiceConfig{
		URI:     grpcSrv.Addr,
		Headers: map[string]string{},
		Secure:  false,
	}, "test-agent", "")
	require.NoError(t, err)

	blockCh := make(chan bool)
	var stopOnce sync.Once
	sess := newSession(httptest.NewRequest("GET", "/duo", nil))
	ws := newWsManager(wrapped)
	var r *runner
	wf := &closeAfterStopStream{
		mockWorkflowStream: mockWorkflowStream{recvError: io.EOF, blockCh: blockCh},
		onStop: func() {
			stopOnce.Do(func() {
				r.stop.acknowledge()
				close(blockCh)
			})
		},
	}
	r = &runner{
		client:        &boundTransport{clientTransport: ws},
		session:       sess,
		streamManager: &streamManager{wf: wf, client: mainClient, session: sess},
		mcpManager:    &mockMcpManager{},
		lease:         held,
		stop:          stopCoordinator{acked: make(chan struct{})},
	}

	require.NoError(t, r.Execute(context.Background()))
	require.NoError(t, r.Close())
	require.True(t, closeAttempted, "ping timeout close must run before Execute returns")
	require.NoError(t, acquireErr, "second lock acquire must succeed before the 1001 is written")

	var closeErr *websocket.CloseError
	require.Eventually(t, func() bool {
		select {
		case readErr := <-saw:
			return errors.As(readErr, &closeErr)
		default:
			return false
		}
	}, 2*time.Second, 10*time.Millisecond)
	require.Equal(t, websocket.CloseGoingAway, closeErr.Code)
	require.Equal(t, closeReasonClientPingTimeout, closeErr.Text)
}

type blockingSendStream struct {
	mockWorkflowStream
	entered chan struct{}
	unblock chan struct{}
	once    sync.Once
}

func (s *blockingSendStream) Send(*pb.ClientEvent) error {
	s.once.Do(func() { close(s.entered) })
	<-s.unblock
	return context.Canceled
}

func TestRunner_Execute_blockedStopSendTimeoutBound(t *testing.T) {
	runCase := func(t *testing.T, cancelCtx bool, waitLimit time.Duration) {
		t.Helper()
		blockCh := make(chan bool)
		unblock := make(chan struct{})
		t.Cleanup(func() { close(unblock) })
		wf := &blockingSendStream{
			mockWorkflowStream: mockWorkflowStream{recvError: errors.New("dws down"), blockCh: blockCh},
			entered:            make(chan struct{}),
			unblock:            unblock,
		}
		sess := newSession(httptest.NewRequest("GET", "/duo", nil))
		r := &runner{
			client:              newWsManager(&mockWebSocketConn{readError: &timeoutError{}}),
			session:             sess,
			streamManager:       &streamManager{wf: wf, session: sess},
			stopWorkflowTimeout: 50 * time.Millisecond,
			stop:                stopCoordinator{acked: make(chan struct{})},
		}

		ctx, cancel := context.WithCancel(context.Background())
		t.Cleanup(cancel)

		done := make(chan error, 1)
		go func() { done <- r.Execute(ctx) }()
		<-wf.entered
		close(blockCh)
		if cancelCtx {
			cancel()
		}

		select {
		case err := <-done:
			require.ErrorContains(t, err, "dws down")
		case <-time.After(waitLimit):
			t.Fatalf("Execute did not return within %s while StopWorkflow Send was blocked", waitLimit)
		}
	}

	t.Run("unblocks immediately when ctx is canceled", func(t *testing.T) {
		runCase(t, true, time.Second)
	})

	t.Run("unblocks at bounded deadline without ctx cancel", func(t *testing.T) {
		runCase(t, false, 8*time.Second)
	})
}

func TestRunner_Close_doesNotWaitForPingTimeoutClose(t *testing.T) {
	grpcSrv := setupTestServer(t)
	mainClient, err := NewClient(&api.DuoWorkflowServiceConfig{
		URI:     grpcSrv.Addr,
		Headers: map[string]string{},
		Secure:  false,
	}, "test-agent", "")
	require.NoError(t, err)

	mockWf := &mockWorkflowStream{}
	conn := &mockWebSocketConn{readError: &timeoutError{}}
	sess := newSession(httptest.NewRequest("GET", "/duo", nil))
	r := &runner{
		client:              newWsManager(conn),
		session:             sess,
		streamManager:       &streamManager{wf: mockWf, client: mainClient, session: sess},
		mcpManager:          &mockMcpManager{},
		stopWorkflowTimeout: 30 * time.Second,
		stop:                stopCoordinator{acked: make(chan struct{})},
	}

	var pingStarted atomic.Bool
	pingDone := make(chan struct{})
	errCh := make(chan error, 1)
	go r.handleClientEvents(errCh, &pingStarted, pingDone)

	require.Eventually(t, func() bool {
		return len(mockWf.getSendEvents()) == 1
	}, 2*time.Second, 10*time.Millisecond)

	closeDone := make(chan error, 1)
	go func() { closeDone <- r.Close() }()

	select {
	case err := <-closeDone:
		require.NoError(t, err)
	case <-time.After(time.Second):
		t.Fatal("Close waited on in-flight ping-timeout stop")
	}
	assert.Equal(t, 1, conn.closeCalls)

	r.stop.acknowledge()
	require.NoError(t, <-errCh)
}
