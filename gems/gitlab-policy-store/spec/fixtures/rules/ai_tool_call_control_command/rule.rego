package governance

# rule 0: ai_tool_call_control

violation contains {"msg": msg, "details": {"rule_index": 0, "pattern": pattern}} if {
	input.tool.facet == "command"
	pattern := {"(^|[;&|]\\s*)(npm|yarn|pnpm)\\s+publish(\\s|$)", "(^|[;&|]\\s*)cargo\\s+publish(\\s|$)", "(^|[;&|]\\s*)docker\\s+buildx\\s+build\\s.*--push(\\s|$)", "(^|[;&|]\\s*)docker\\s+push(\\s|$)", "(^|[;&|]\\s*)gem\\s+push(\\s|$)", "(^|[;&|]\\s*)helm\\s+push(\\s|$)", "(^|[;&|]\\s*)twine\\s+upload(\\s|$)"}[_]
	regex.match(pattern, input.command.raw)
	msg := "the command matches a blocked pattern"
}
