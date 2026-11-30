local _, addonTable = ...

--- Pure helpers for config parsing, message matching, map resolution and whisper formatting.
--- Nothing in here touches addon state, so it can be exercised with plain Lua.
addonTable.util = {}
