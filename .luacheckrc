std = "lua51"
read_globals = { rex = { other_fields = true }, "arg" }
max_line_length = false
files["tools/preview.lua"] = {globals = {"render", "os.getenv"}}
