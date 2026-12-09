-- storage.lua - Runtime-aware persistence adapter.
-- Executor file APIs are optional; without them, data lasts for this session only.

local Utils = require(script.Parent.utils)
local Models = require(script.Parent.models)

local Storage = {}
Storage.__index = Storage

function Storage.new()
	return setmetatable({
		memory = {},
		savePath = "",
	}, Storage)
end

function Storage:hasPersistentStorage()
	return type(writefile) == "function" and type(readfile) == "function"
end

function Storage:readFile(path)
	if type(readfile) == "function" then
		local ok, content = pcall(readfile, path)
		if ok and type(content) == "string" then
			return content
		end
	end
	return self.memory[path]
end

function Storage:writeFile(path, content)
	if type(writefile) == "function" then
		local ok = pcall(writefile, path, content)
		if ok then return true end
	end

	self.memory[path] = content
	return true
end

function Storage:saveBrain(brain, modelKey)
	local config = Models[modelKey]
	if not config then return false end

	local data = {
		version = 2,
		modelKey = modelKey,
		markov = {
			unigram = brain.markov.unigram,
			bigram = brain.markov.bigram,
			trigram = brain.markov.trigram,
		},
		bayes = {
			classCounts = brain.bayes.classCounts,
			wordCounts = brain.bayes.wordCounts,
			totalDocs = brain.bayes.totalDocs,
			vocab = brain.bayes.vocab,
		},
		sessions = brain.sessions,
		currentSessionId = brain.currentSessionId,
		effectiveParams = brain.effectiveParams,
		learningRate = brain.learningRate,
		stats = {
			totalInputTokens = brain.totalInputTokens,
			totalOutputTokens = brain.totalOutputTokens,
		},
	}

	local json, ok = Utils.safeJSONEncode(data)
	if not ok or not json then
		warn("[ChatMind] Could not encode saved data")
		return false
	end

	return self:writeFile(self.savePath .. config.saveFile, json)
end

function Storage:loadBrain(modelKey)
	local config = Models[modelKey]
	if not config then return nil end

	local content = self:readFile(self.savePath .. config.saveFile)
	if not content then return nil end

	local data, ok = Utils.safeJSONDecode(content)
	if not ok or type(data) ~= "table" then return nil end
	return data
end

function Storage:compressSession(session, modelKey)
	local data = {v = 2, m = modelKey, t = session.title, msgs = {}}
	for _, msg in ipairs(session.messages) do
		table.insert(data.msgs, {
			r = msg.role == "bot" and "b" or "u",
			t = msg.text,
		})
	end

	local encoded, ok = Utils.safeJSONEncode(data)
	if ok then return encoded end
	return nil
end

function Storage:decompressSession(compressed)
	local data, ok = Utils.safeJSONDecode(compressed)
	if not ok or type(data) ~= "table" then return nil end

	local session = {
		id = "imported_" .. os.time(),
		title = data.t or "Imported Chat",
		messages = {},
		createdAt = os.time(),
	}
	for _, msg in ipairs(data.msgs or {}) do
		table.insert(session.messages, {
			role = msg.r == "b" and "bot" or "user",
			text = msg.t or "",
			timestamp = os.time(),
		})
	end
	return session
end

function Storage:clearData(modelKey)
	local config = Models[modelKey]
	if not config then return false end
	return self:writeFile(self.savePath .. config.saveFile, "{}")
end

function Storage:exportToText(session)
	local lines = {
		"Chat: " .. session.title,
		"=" .. string.rep("=", #session.title + 6),
		"",
	}
	for _, msg in ipairs(session.messages) do
		local prefix = msg.role == "bot" and "Bot" or "You"
		table.insert(lines, prefix .. ": " .. msg.text)
	end
	return table.concat(lines, "\n")
end

return Storage
