-- neural_lm.lua - Tiny byte-level neural language model.
-- A real trainable feed-forward neural LM: token embeddings -> tanh hidden layer
-- -> next-byte softmax. It is intentionally small enough to benchmark in Luau.
-- Training data is prompt/response pairs from an offline teacher distillation run.

local NeuralLM = {}
NeuralLM.__index = NeuralLM

local BYTE_COUNT = 256
local BOS = 256
local EMBEDDING_SIZE = 4
local CONTEXT_SIZE = 64
local HIDDEN_SIZE = 24
local MODEL_VERSION = 1

local function makeArray(n, value)
	local out = table.create and table.create(n) or {}
	for i = 1, n do out[i] = value or 0 end
	return out
end

local function seededRandom(seed)
	local state = seed or 1729
	return function(scale)
		state = (state * 48271) % 2147483647
		return ((state / 2147483647) * 2 - 1) * scale
	end
end

local function cloneMatrix(matrix)
	local out = {}
	for i, row in ipairs(matrix or {}) do
		out[i] = table.clone and table.clone(row) or {table.unpack(row)}
	end
	return out
end

local function newMatrix(rows, cols, random, scale)
	local matrix = table.create and table.create(rows) or {}
	for r = 1, rows do
		local row = table.create and table.create(cols) or {}
		for c = 1, cols do row[c] = random(scale) end
		matrix[r] = row
	end
	return matrix
end

local function bytes(text)
	local result = table.create and table.create(#text) or {}
	for i = 1, #text do result[i] = string.byte(text, i) end
	return result
end

local function makeContext(tokens, nextIndex)
	local context = table.create and table.create(CONTEXT_SIZE) or {}
	local first = nextIndex - CONTEXT_SIZE - 1
	for slot = 1, CONTEXT_SIZE do
		local sourceIndex = first + slot
		context[slot] = sourceIndex >= 1 and tokens[sourceIndex] or BOS
	end
	return context
end

local function softmax(logits)
	local maxLogit = -math.huge
	for i = 1, BYTE_COUNT do
		if logits[i] > maxLogit then maxLogit = logits[i] end
	end
	local probs = table.create and table.create(BYTE_COUNT) or {}
	local total = 0
	for i = 1, BYTE_COUNT do
		local p = math.exp(logits[i] - maxLogit)
		probs[i] = p
		total += p
	end
	for i = 1, BYTE_COUNT do probs[i] /= total end
	return probs
end

local function forward(self, context)
	local input = table.create and table.create(CONTEXT_SIZE * self.embeddingSize) or {}
	local offset = 0
	for slot = 1, CONTEXT_SIZE do
		local embedding = self.embeddings[context[slot] + 1]
		for j = 1, self.embeddingSize do
			offset += 1
			input[offset] = embedding[j]
		end
	end

	local hidden = table.create and table.create(self.hiddenSize) or {}
	for h = 1, self.hiddenSize do
		local sum = self.bias1[h]
		local row = self.weight1[h]
		for i = 1, #input do sum += row[i] * input[i] end
		hidden[h] = math.tanh(sum)
	end

	local logits = table.create and table.create(BYTE_COUNT) or {}
	for token = 1, BYTE_COUNT do
		local sum = self.bias2[token]
		local row = self.weight2[token]
		for h = 1, self.hiddenSize do sum += row[h] * hidden[h] end
		logits[token] = sum
	end
	return input, hidden, logits
end

function NeuralLM.new(weights)
	local self = setmetatable({}, NeuralLM)
	self.embeddingSize = EMBEDDING_SIZE
	self.contextSize = CONTEXT_SIZE
	self.hiddenSize = HIDDEN_SIZE
	self.version = MODEL_VERSION

	if weights and weights.version == MODEL_VERSION then
		self.embeddings = cloneMatrix(weights.embeddings)
		self.weight1 = cloneMatrix(weights.weight1)
		self.bias1 = table.clone and table.clone(weights.bias1) or {table.unpack(weights.bias1)}
		self.weight2 = cloneMatrix(weights.weight2)
		self.bias2 = table.clone and table.clone(weights.bias2) or {table.unpack(weights.bias2)}
		self.trained = weights.trained == true
	else
		local random = seededRandom()
		self.embeddings = newMatrix(BYTE_COUNT + 1, EMBEDDING_SIZE, random, 0.12)
		self.weight1 = newMatrix(HIDDEN_SIZE, CONTEXT_SIZE * EMBEDDING_SIZE, random, 0.035)
		self.bias1 = makeArray(HIDDEN_SIZE, 0)
		self.weight2 = newMatrix(BYTE_COUNT, HIDDEN_SIZE, random, 0.035)
		self.bias2 = makeArray(BYTE_COUNT, 0)
		self.trained = false
	end
	return self
end

-- One SGD update using cross-entropy loss for a single target byte.
function NeuralLM:trainNext(context, targetByte, learningRate)
	local input, hidden, logits = forward(self, context)
	local probs = softmax(logits)
	local loss = -math.log(math.max(probs[targetByte + 1], 1e-12))
	local dLogits = probs
	dLogits[targetByte + 1] -= 1

	local dHidden = table.create and table.create(self.hiddenSize) or {}
	for h = 1, self.hiddenSize do
		local gradient = 0
		for token = 1, BYTE_COUNT do
			gradient += self.weight2[token][h] * dLogits[token]
		end
		dHidden[h] = gradient * (1 - hidden[h] * hidden[h])
	end

	local dInput = table.create and table.create(#input) or {}
	for i = 1, #input do dInput[i] = 0 end
	for h = 1, self.hiddenSize do
		local row = self.weight1[h]
		for i = 1, #input do dInput[i] += row[i] * dHidden[h] end
	end

	for token = 1, BYTE_COUNT do
		local gradient = dLogits[token] * learningRate
		local row = self.weight2[token]
		for h = 1, self.hiddenSize do row[h] -= gradient * hidden[h] end
		self.bias2[token] -= gradient
	end
	for h = 1, self.hiddenSize do
		local gradient = dHidden[h] * learningRate
		local row = self.weight1[h]
		for i = 1, #input do row[i] -= gradient * input[i] end
		self.bias1[h] -= gradient
	end
	for slot = 1, CONTEXT_SIZE do
		local tokenId = context[slot] + 1
		local embedding = self.embeddings[tokenId]
		local offset = (slot - 1) * self.embeddingSize
		for j = 1, self.embeddingSize do
			embedding[j] -= learningRate * dInput[offset + j]
		end
	end
	return loss
end

local function pairSequence(prompt, response)
	local prefix = "user: " .. prompt .. "\nassistant: "
	local all = bytes(prefix .. response .. "\n")
	return all, #prefix + 1
end

function NeuralLM:lossPair(prompt, response)
	local sequence, firstTarget = pairSequence(prompt, response)
	local total, count = 0, 0
	for i = firstTarget, #sequence do
		local _, _, logits = forward(self, makeContext(sequence, i))
		local probs = softmax(logits)
		total -= math.log(math.max(probs[sequence[i] + 1], 1e-12))
		count += 1
	end
	return total / math.max(1, count)
end

function NeuralLM:trainPairs(pairs, options)
	options = options or {}
	local epochs = math.max(1, options.epochs or 1)
	local learningRate = options.learningRate or 0.025
	local totalLoss, totalBytes = 0, 0
	for _ = 1, epochs do
		for _, pair in ipairs(pairs) do
			local sequence, firstTarget = pairSequence(pair.prompt, pair.response)
			for i = firstTarget, #sequence do
				totalLoss += self:trainNext(makeContext(sequence, i), sequence[i], learningRate)
				totalBytes += 1
			end
		end
	end
	self.trained = totalBytes > 0
	return totalLoss / math.max(1, totalBytes), totalBytes
end

function NeuralLM:generate(prompt, maxBytes, temperature)
	local prefix = bytes("user: " .. (prompt or "") .. "\nassistant: ")
	maxBytes = maxBytes or 160
	temperature = math.max(0.15, temperature or 0.8)
	local generated = {}
	local sequence = table.clone and table.clone(prefix) or {table.unpack(prefix)}
	for _ = 1, maxBytes do
		local _, _, logits = forward(self, makeContext(sequence, #sequence + 1))
		for token = 1, BYTE_COUNT do
			local byte = token - 1
			if byte ~= 10 and (byte < 32 or byte > 126) then
				logits[token] = -math.huge
			else
				logits[token] /= temperature
			end
		end
		local probs = softmax(logits)
		local draw, cumulative, picked = math.random(), 0, BYTE_COUNT - 1
		for token = 1, BYTE_COUNT do
			cumulative += probs[token]
			if draw <= cumulative then picked = token - 1; break end
		end
		if picked == 10 or picked == 13 then break end
		generated[#generated + 1] = string.char(picked)
		sequence[#sequence + 1] = picked
	end
	return table.concat(generated)
end

function NeuralLM:toTable()
	return {
		version = self.version,
		trained = self.trained,
		embeddings = self.embeddings,
		weight1 = self.weight1,
		bias1 = self.bias1,
		weight2 = self.weight2,
		bias2 = self.bias2,
	}
end

NeuralLM.Config = {
	byteCount = BYTE_COUNT,
	bosToken = BOS,
	embeddingSize = EMBEDDING_SIZE,
	contextSize = CONTEXT_SIZE,
	hiddenSize = HIDDEN_SIZE,
	parameterCount = (BYTE_COUNT + 1) * EMBEDDING_SIZE
		+ HIDDEN_SIZE * CONTEXT_SIZE * EMBEDDING_SIZE
		+ HIDDEN_SIZE + BYTE_COUNT * HIDDEN_SIZE + BYTE_COUNT,
}

return NeuralLM
