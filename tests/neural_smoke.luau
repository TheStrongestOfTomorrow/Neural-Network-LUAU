local NeuralLM = require("../src/modules/neural_lm")

local model = NeuralLM.new(nil)
local bundledWeights = require("../src/modules/neural_weights")
local bundledModel = NeuralLM.new(bundledWeights)
if bundledWeights.version == 1 then
	assert(bundledModel.trained, "bundled checkpoint did not load as trained")
	local bundledLoss = bundledModel:lossPair("hello", "hi")
	assert(bundledLoss == bundledLoss and bundledLoss < math.huge, "bundled checkpoint has invalid weights")
end

local pair = {prompt = "x", response = "a"}
local before = model:lossPair(pair.prompt, pair.response)
local trainLoss, targets = model:trainPairs({pair}, {epochs = 20, learningRate = 0.04})
local after = model:lossPair(pair.prompt, pair.response)

assert(targets > 0, "trainer did not process any target bytes")
assert(trainLoss == trainLoss, "training loss is NaN")
assert(after < before, string.format("student loss did not fall: %.5f -> %.5f", before, after))
assert(model.trained, "trained flag was not set")

local generated = model:generate("x", 12, 0.2)
assert(type(generated) == "string", "generation did not return text")
assert(generated:find("[^ -~]") == nil, "generation emitted a non-printable byte")

local restored = NeuralLM.new(model:toTable())
local restoredLoss = restored:lossPair(pair.prompt, pair.response)
assert(math.abs(restoredLoss - after) < 1e-6, "serialized checkpoint changed model loss")

print(string.format("neural smoke passed: %.5f -> %.5f (%d targets)", before, after, targets))
