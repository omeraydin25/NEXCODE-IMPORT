package governance

# rule 0: ai_tool_call_control

violation contains {"msg": msg, "details": {"rule_index": 0, "pattern": pattern}} if {
	input.tool.facet == "file"
	input.file.operation in {"edit", "read"}
	pattern := {"(^|/)\\.env$"}[_]
	regex.match(pattern, input.file.path)
	msg := "the file operation matches a blocked path"
}
