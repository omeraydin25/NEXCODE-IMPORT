package duoworkflow

import (
	"cmp"
	"encoding/json"
	"fmt"
	"net/http"
	"net/url"

	pb "gitlab.com/gitlab-org/modelops/applied-ml/code-suggestions/ai-assist/clients/gopb/contract"
)

const (
	catalogItemsSchemaVersion = 2
	catalogItemsAgentType     = "agent"
	catalogItemsAiCatalog     = "ai-catalog"
	catalogItemsWorkspace     = "workspace"
)

// catalogItemsAnswer holds the fields Workhorse reads from a catalog_items schema 2 response.
type catalogItemsAnswer struct {
	SchemaVersion int `json:"schema_version"`
	Item          struct {
		SubItems              []catalogSubItem `json:"sub_items"`
		SubItemsSkippedReason string           `json:"sub_items_skipped_reason"`
	} `json:"item"`
}

type catalogSubItem struct {
	Source      string `json:"source"`
	ItemType    string `json:"item_type"`
	ItemID      string `json:"item_id"`
	Version     string `json:"version"`
	Name        string `json:"name"`
	Description string `json:"description"`
	Definition  struct {
		Prompt  string   `json:"prompt"`
		Toolset []string `json:"toolset"`
	} `json:"definition"`
	Error *struct {
		Code    string `json:"code"`
		Message string `json:"message"`
	} `json:"error"`
}

// catalogItemsPath is the Rails endpoint that serves a PullAiCatalogItems action.
func catalogItemsPath(workflowID string, pull *pb.PullAiCatalogItems) string {
	path := fmt.Sprintf(
		"/api/v4/ai/duo_workflows/workflows/%s/catalog_items?requested_schema=%d",
		url.PathEscape(workflowID), catalogItemsSchemaVersion,
	)
	if pull.GetWorkspaceAgents() {
		path += "&workspace_agents=true"
	}
	return path
}

// aiCatalogItemsFrom turns Rails' catalog_items response into the answer to pull.
func aiCatalogItemsFrom(resp *pb.HttpResponse, pull *pb.PullAiCatalogItems) *pb.AiCatalogItems {
	status := resp.GetStatusCode()
	if resp.GetError() != "" {
		return &pb.AiCatalogItems{StatusCode: status, Error: resp.GetError()}
	}
	if status < http.StatusOK || status >= http.StatusMultipleChoices {
		return &pb.AiCatalogItems{StatusCode: status, Error: railsErrorMessage(resp)}
	}

	var answer catalogItemsAnswer
	err := json.Unmarshal([]byte(resp.GetBody()), &answer)
	if err != nil || answer.SchemaVersion != catalogItemsSchemaVersion {
		return &pb.AiCatalogItems{
			StatusCode: status,
			Error:      fmt.Sprintf("GitLab did not answer with catalog items schema %d", catalogItemsSchemaVersion),
		}
	}

	items := &pb.AiCatalogItems{StatusCode: status, SkippedReason: answer.Item.SubItemsSkippedReason}
	if pull.GetWorkspaceAgents() {
		items.WorkspaceAgents = workspaceAgentsFrom(answer.Item.SubItems)
	} else {
		items.AiCatalogAgents = aiCatalogAgentsFrom(answer.Item.SubItems)
	}
	return items
}

func workspaceAgentsFrom(subItems []catalogSubItem) []*pb.WorkspaceAgent {
	var agents []*pb.WorkspaceAgent
	for _, sub := range subItems {
		if sub.Source != catalogItemsWorkspace || sub.ItemType != catalogItemsAgentType {
			continue
		}
		agents = append(agents, &pb.WorkspaceAgent{
			Name:        sub.Name,
			Description: sub.Description,
			Toolset:     sub.Definition.Toolset,
			Prompt:      sub.Definition.Prompt,
		})
	}
	return agents
}

func aiCatalogAgentsFrom(subItems []catalogSubItem) []*pb.AiCatalogAgent {
	var agents []*pb.AiCatalogAgent
	for _, sub := range subItems {
		if sub.Source != catalogItemsAiCatalog || sub.ItemType != catalogItemsAgentType {
			continue
		}
		agent := &pb.AiCatalogAgent{ItemId: sub.ItemID, Version: sub.Version, Name: sub.Name, Description: sub.Description}
		if sub.Error != nil {
			agent.Error = cmp.Or(sub.Error.Message, sub.Error.Code)
		} else {
			agent.Prompt = sub.Definition.Prompt
			agent.Toolset = sub.Definition.Toolset
		}
		agents = append(agents, agent)
	}
	return agents
}

// railsErrorMessage returns the message of a Rails API error, or the status text when the body has none.
func railsErrorMessage(resp *pb.HttpResponse) string {
	var body struct {
		Message any `json:"message"`
	}
	if json.Unmarshal([]byte(resp.GetBody()), &body) == nil && body.Message != nil {
		if message := fmt.Sprint(body.Message); message != "" {
			return message
		}
	}
	// DWS takes an empty error as success.
	return cmp.Or(http.StatusText(int(resp.GetStatusCode())), fmt.Sprintf("HTTP %d", resp.GetStatusCode()))
}
