package governance

# rule 0: ai_tool_call_control

violation contains {"msg": msg, "details": {"rule_index": 0, "server_pattern": server_pattern, "input_pattern": input_pattern}} if {
	input.tool.facet == "mcp"
	server_pattern := {"postgres"}[_]
	regex.match(server_pattern, input.mcp.server)
	input_pattern := {"(?i)\\bdrop\\s+table\\b"}[_]
	regex.match(input_pattern, input.mcp.input)
	msg := "the MCP tool call matches a blocked pattern"
}
