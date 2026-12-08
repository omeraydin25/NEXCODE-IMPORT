package duoworkflow

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/prometheus/client_golang/prometheus/testutil"
	"github.com/sirupsen/logrus"
	logrustest "github.com/sirupsen/logrus/hooks/test"
	"github.com/stretchr/testify/require"
	pb "gitlab.com/gitlab-org/modelops/applied-ml/code-suggestions/ai-assist/clients/gopb/contract"
	"google.golang.org/protobuf/proto"

	"gitlab.com/gitlab-org/gitlab/workhorse/internal/testhelper"
)

func newTestDispatcher(t *testing.T, wf *mockWorkflowStream, client clientTransport, mcp mcpManager, backend http.Handler) *actionDispatcher {
	t.Helper()

	sess := newSession(httptest.NewRequest(http.MethodGet, "/duo", nil))
	sm := newTestStreamManager(t, wf)
	sm.session = sess

	return &actionDispatcher{
		session:     sess,
		client:      client,
		httpActions: &runHTTPActionHandler{backend: backend, session: sess},
		mcp:         mcp,
		streams:     sm,
		pending:     &pendingActions{},
	}
}

func httpAction(path string) *pb.Action {
	return &pb.Action{
		RequestID: "req-http",
		Action: &pb.Action_RunHTTPRequest{
			RunHTTPRequest: &pb.RunHTTPRequest{Method: http.MethodGet, Path: path},
		},
	}
}

// newLogHook captures what the standard logger logs until the test ends.
func newLogHook(t *testing.T) *logrustest.Hook {
	t.Helper()

	logger := logrus.StandardLogger()
	hook := &logrustest.Hook{}
	previous := logger.ReplaceHooks(logrus.LevelHooks{})
	logger.AddHook(hook)
	t.Cleanup(func() { logger.ReplaceHooks(previous) })

	return hook
}

// entriesWithPrefix returns the entries whose message starts with prefix, so
// that a test isn't thrown off by logs from unrelated goroutines.
func entriesWithPrefix(hook *logrustest.Hook, prefix string) []*logrus.Entry {
	var entries []*logrus.Entry
	for _, e := range hook.AllEntries() {
		if strings.HasPrefix(e.Message, prefix) {
			entries = append(entries, e)
		}
	}
	return entries
}

func TestActionDispatcher_classify(t *testing.T) {
	tests := []struct {
		name                      string
		action                    *pb.Action
		hasTool                   bool
		railsGrantedAiCatalogPull bool
		want                      string
	}{
		{name: "HTTP request", action: httpAction("/api/v4/user"), want: actionTypeHTTP},
		{name: "AI Catalog pull", action: pullAction(false), want: actionTypeCatalogItems},
		{name: "workspace agents pull that Rails did not grant", action: pullAction(true), want: actionTypeClient},
		{
			name:                      "workspace agents pull that Rails granted",
			action:                    pullAction(true),
			railsGrantedAiCatalogPull: true,
			want:                      actionTypeCatalogItems,
		},
		{name: "MCP tool Workhorse knows", action: mcpAction("req-mcp", "gitlab_get_issue"), hasTool: true, want: actionTypeMCP},
		{name: "MCP tool from the client", action: mcpAction("req-mcp", "local_tool"), want: actionTypeClient},
		{
			name:   "self-hosted tracking",
			action: &pb.Action{Action: &pb.Action_TrackLlmCallForSelfHosted{TrackLlmCallForSelfHosted: &pb.TrackLlmCallForSelfHosted{}}},
			want:   actionTypeSelfHostedTracking,
		},
		{name: "checkpoint", action: &pb.Action{Action: &pb.Action_NewCheckpoint{NewCheckpoint: &pb.NewCheckpoint{}}}, want: actionTypeClient},
		{name: "command", action: &pb.Action{Action: &pb.Action_RunCommand{RunCommand: &pb.RunCommandAction{}}}, want: actionTypeClient},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			d := &actionDispatcher{
				mcp:                       &mockMcpManager{hasToolResult: tt.hasTool},
				railsGrantedAiCatalogPull: tt.railsGrantedAiCatalogPull,
			}

			require.Equal(t, tt.want, d.classify(tt.action))
		})
	}
}

func TestRunner_actionDispatcher_workspaceAgentsPullFollowsRailsGrant(t *testing.T) {
	tests := []struct {
		name               string
		serverCapabilities []string
		want               string
	}{
		{name: "Rails granted the AI Catalog pull", serverCapabilities: []string{"pull_ai_catalog_items"}, want: actionTypeCatalogItems},
		{name: "Rails did not grant it", serverCapabilities: []string{"advanced_search"}, want: actionTypeClient},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			r := &runner{serverCapabilities: tt.serverCapabilities}

			require.Equal(t, tt.want, r.actionDispatcher().classify(pullAction(true)))
		})
	}
}

func pullAction(workspaceAgents bool) *pb.Action {
	return &pb.Action{
		RequestID: "req-pull",
		Action: &pb.Action_PullAiCatalogItems{
			PullAiCatalogItems: &pb.PullAiCatalogItems{WorkspaceAgents: workspaceAgents},
		},
	}
}

func TestActionDispatcher_dispatch_pullAiCatalogItems(t *testing.T) {
	testhelper.ConfigureSecret()

	const path = "/api/v4/ai/duo_workflows/workflows/42/catalog_items?requested_schema=2"
	tests := []struct {
		name            string
		workspaceAgents bool
		railsGrants     bool
		status          int
		body            string
		abort           bool
		wantPath        string
		want            *pb.AiCatalogItems
	}{
		{
			name:   "the AI Catalog agents, a refused one included",
			status: http.StatusOK,
			body: `{"schema_version":2,"item":{"sub_items":[` +
				`{"source":"ai-catalog","item_type":"agent","item_id":"53","version":"3.1.0","name":"Reviewer",` +
				`"description":"Reviews.","definition":{"prompt":"Review.","toolset":["read_file"]}},` +
				`{"source":"ai-catalog","item_type":"agent","item_id":"54","version":"2.0.0",` +
				`"error":{"code":"unknown_item","message":"Not found"}},` +
				`{"source":"workspace","item_type":"agent","item_id":"w","name":"w","definition":{"prompt":"W."}}]}}`,
			wantPath: path,
			want: &pb.AiCatalogItems{StatusCode: http.StatusOK, AiCatalogAgents: []*pb.AiCatalogAgent{
				{
					ItemId: "53", Version: "3.1.0", Name: "Reviewer", Description: "Reviews.",
					Prompt: "Review.", Toolset: []string{"read_file"},
				},
				{ItemId: "54", Version: "2.0.0", Error: "Not found"},
			}},
		},
		{
			name:            "only the workspace agents, for a pull Rails granted",
			workspaceAgents: true,
			railsGrants:     true,
			status:          http.StatusOK,
			body: `{"schema_version":2,"item":{"sub_items":[` +
				`{"source":"workspace","item_type":"agent","item_id":"reviewer","name":"reviewer",` +
				`"description":"Reviews diffs.","definition":{"prompt":"Be picky.","toolset":["grep"]}}]}}`,
			wantPath: path + "&workspace_agents=true",
			want: &pb.AiCatalogItems{StatusCode: http.StatusOK, WorkspaceAgents: []*pb.WorkspaceAgent{
				{Name: "reviewer", Description: "Reviews diffs.", Toolset: []string{"grep"}, Prompt: "Be picky."},
			}},
		},
		{
			name:   "a setting turned the AI Catalog agents off",
			status: http.StatusOK,
			body:   `{"schema_version":2,"item":{"sub_items":[],"sub_items_skipped_reason":"feature_flag_disabled"}}`,
			want:   &pb.AiCatalogItems{StatusCode: http.StatusOK, SkippedReason: "feature_flag_disabled"},
		},
		{
			name:   "Rails refused the request",
			status: http.StatusNotFound,
			body:   `{"message":"404 Not found"}`,
			want:   &pb.AiCatalogItems{StatusCode: http.StatusNotFound, Error: "404 Not found"},
		},
		{
			name:   "Rails refused the request with an empty message",
			status: http.StatusInternalServerError,
			body:   `{"message":""}`,
			want:   &pb.AiCatalogItems{StatusCode: http.StatusInternalServerError, Error: "Internal Server Error"},
		},
		{
			name:   "an answer that is not schema 2",
			status: http.StatusOK,
			body:   `{"schema_version":1,"item":{}}`,
			want:   &pb.AiCatalogItems{StatusCode: http.StatusOK, Error: "GitLab did not answer with catalog items schema 2"},
		},
		{
			name:   "a body that failed after a 2xx header",
			status: http.StatusOK,
			body:   `{"schema_version":2,`,
			abort:  true,
			want:   &pb.AiCatalogItems{StatusCode: http.StatusOK, Error: errRequestAborted.Error()},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			var gotPath string
			backend := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				gotPath = r.URL.RequestURI()
				w.WriteHeader(tt.status)
				_, _ = w.Write([]byte(tt.body))
				if tt.abort {
					panic(http.ErrAbortHandler)
				}
			})
			wf := &mockWorkflowStream{}
			d := newTestDispatcher(t, wf, newWsManager(&mockWebSocketConn{}), &mockMcpManager{}, backend)
			d.session.setWorkflowID("42")
			d.railsGrantedAiCatalogPull = tt.railsGrants

			require.NoError(t, d.dispatch(context.Background(), pullAction(tt.workspaceAgents)))

			if tt.wantPath != "" {
				require.Equal(t, tt.wantPath, gotPath)
			}
			events := wf.getSendEvents()
			require.Len(t, events, 1)
			response := events[0].GetActionResponse()
			require.Equal(t, "req-pull", response.GetRequestID())
			require.True(t, proto.Equal(tt.want, response.GetAiCatalogItems()), "got %v", response.GetAiCatalogItems())
		})
	}
}

func TestActionDispatcher_dispatch_metrics(t *testing.T) {
	testhelper.ConfigureSecret()

	errorStatusBackend := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
	})
	abortingBackend := http.HandlerFunc(func(_ http.ResponseWriter, _ *http.Request) {
		panic(http.ErrAbortHandler)
	})
	skippedItemsBackend := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"schema_version":2,"item":{"sub_items":[],"sub_items_skipped_reason":"feature_flag_disabled"}}`))
	})
	toolError := &pb.ClientEvent{Response: &pb.ClientEvent_ActionResponse{ActionResponse: &pb.ActionResponse{
		ResponseType: &pb.ActionResponse_PlainTextResponse{PlainTextResponse: &pb.PlainTextResponse{Error: "not found"}},
	}}}

	tests := []struct {
		name        string
		action      *pb.Action
		backend     http.Handler
		mcp         *mockMcpManager
		client      clientTransport
		sendErr     error
		wantType    string
		wantOutcome string
		wantErr     bool
	}{
		{
			name:        "an HTTP error status is still an answer",
			action:      httpAction("/api/v4/user"),
			backend:     errorStatusBackend,
			wantType:    actionTypeHTTP,
			wantOutcome: actionOutcomeOK,
		},
		{
			name:        "an HTTP request that could not complete",
			action:      httpAction("/api/v4/user"),
			backend:     abortingBackend,
			wantType:    actionTypeHTTP,
			wantOutcome: actionOutcomeError,
		},
		{
			name:        "an HTTP request that can't be built",
			action:      httpAction("/api/v4/projects/%zz"),
			backend:     errorStatusBackend,
			wantType:    actionTypeHTTP,
			wantOutcome: actionOutcomeError,
		},
		{
			name:        "an MCP tool that reports an error",
			action:      mcpAction("req-mcp", "gitlab_get_issue"),
			mcp:         &mockMcpManager{hasToolResult: true, callToolResult: toolError},
			wantType:    actionTypeMCP,
			wantOutcome: actionOutcomeError,
		},
		{
			name:        "an MCP call that fails",
			action:      mcpAction("req-mcp", "gitlab_get_issue"),
			mcp:         &mockMcpManager{hasToolResult: true, callToolError: errors.New("connection refused")},
			wantType:    actionTypeMCP,
			wantOutcome: actionOutcomeError,
		},
		{
			name:        "an AI Catalog pull that a setting turned off is an answer",
			action:      pullAction(false),
			backend:     skippedItemsBackend,
			wantType:    actionTypeCatalogItems,
			wantOutcome: actionOutcomeOK,
		},
		{
			name:        "an AI Catalog pull that Rails did not serve",
			action:      pullAction(false),
			backend:     errorStatusBackend,
			wantType:    actionTypeCatalogItems,
			wantOutcome: actionOutcomeError,
		},
		{
			name:        "an action the client can't execute",
			action:      mcpAction("req-mcp", "local_tool"),
			client:      &unsupportedActionTransport{},
			wantType:    actionTypeClient,
			wantOutcome: actionOutcomeError,
		},
		{
			name:        "a response that can't be sent",
			action:      httpAction("/api/v4/user"),
			backend:     errorStatusBackend,
			sendErr:     errors.New("stream closed"),
			wantType:    actionTypeHTTP,
			wantOutcome: actionOutcomeFatal,
			wantErr:     true,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			mcp := tt.mcp
			if mcp == nil {
				mcp = &mockMcpManager{}
			}
			client := tt.client
			if client == nil {
				client = newWsManager(&mockWebSocketConn{})
			}
			d := newTestDispatcher(t, &mockWorkflowStream{sendError: tt.sendErr}, client, mcp, tt.backend)
			d.session.setWorkflowID("42")

			counter := actionsTotal.WithLabelValues(tt.wantType, tt.wantOutcome)
			before := testutil.ToFloat64(counter)

			err := d.dispatch(context.Background(), tt.action)
			if tt.wantErr {
				require.Error(t, err)
			} else {
				require.NoError(t, err)
			}

			require.InDelta(t, before+1, testutil.ToFloat64(counter), 0)
			require.Zero(t, testutil.ToFloat64(actionsInFlight.WithLabelValues(tt.wantType)))
		})
	}
}

func TestActionDispatcher_dispatch_logging(t *testing.T) {
	testhelper.ConfigureSecret()

	hook := newLogHook(t)

	backend := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	})

	t.Run("logs one line per HTTP action, without the query string", func(t *testing.T) {
		hook.Reset()
		d := newTestDispatcher(t, &mockWorkflowStream{}, newWsManager(&mockWebSocketConn{}), &mockMcpManager{}, backend)

		require.NoError(t, d.dispatch(context.Background(), httpAction("/api/v4/search?search=secret")))

		entries := entriesWithPrefix(hook, "Handled action")
		require.Len(t, entries, 1)
		require.Equal(t, "/api/v4/search", entries[0].Data["path"])
		require.Equal(t, actionTypeHTTP, entries[0].Data["action_type"])
		require.Equal(t, "runHTTPRequest", entries[0].Data["action"])
		require.EqualValues(t, http.StatusOK, entries[0].Data["status_code"])
		require.Positive(t, entries[0].Data["response_size"])
	})

	t.Run("doesn't log actions forwarded to the client", func(t *testing.T) {
		hook.Reset()
		d := newTestDispatcher(t, &mockWorkflowStream{}, newWsManager(&mockWebSocketConn{}), &mockMcpManager{}, backend)

		checkpoint := &pb.Action{Action: &pb.Action_NewCheckpoint{NewCheckpoint: &pb.NewCheckpoint{}}}
		require.NoError(t, d.dispatch(context.Background(), checkpoint))

		require.Empty(t, entriesWithPrefix(hook, "Handled action"))
	})
}
