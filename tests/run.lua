-- The fixtures mock data.raw and mutate it with legacy recipe fields and positional ingredients that the Factorio 2.1
-- prototype annotations do not describe, so these checks are off for this file only.
---@diagnostic disable: need-check-nil, undefined-field, inject-field, assign-type-mismatch
local native_require = require

function require(name)
  return native_require((name:gsub("^__razi_lib__/", "")))
end

table.deepcopy = function(value)
  if type(value) ~= "table" then return value end
  local copy = {}
  for key, entry in pairs(value) do copy[table.deepcopy(key)] = table.deepcopy(entry) end
  return copy
end

data = {
  raw = {
    recipe = {
      alpha = { type = "recipe", name = "alpha", ingredients = { { "iron-plate", 1 } }, result = "gear" },
      beta = { type = "recipe", name = "beta", ingredients = {}, results = {} },
    },
    technology = {
      automation = { type = "technology", name = "automation", unit = { count = 10, ingredients = {}, time = 30 } },
      logistics = { type = "technology", name = "logistics", unit = { count = 20, ingredients = {}, time = 30 } },
    },
    item = {
      gear = { type = "item", name = "gear", stack_size = 100 },
      plate = { type = "item", name = "plate", stack_size = 100 },
    },
    tool = {
      ["automation-science-pack"] = { type = "tool", name = "automation-science-pack" },
      ["logistic-science-pack"] = { type = "tool", name = "logistic-science-pack" },
    },
    ["space-connection"] = {
      ["nauvis-vulcanus"] = { type = "space-connection", name = "nauvis-vulcanus", from = "nauvis", to = "vulcanus" },
      ["vulcanus-fulgora"] = { type = "space-connection", name = "vulcanus-fulgora", from = "vulcanus", to = "fulgora" },
    },
  },
}

local passed = 0
local function test(name, callback)
  local ok, message = pcall(callback)
  if not ok then error(("FAIL %s: %s"):format(name, message), 0) end
  passed = passed + 1
end

local Recipe = require("__razi_lib__/lib/recipe")
local Technology = require("__razi_lib__/lib/technology")
local Prototype = require("__razi_lib__/lib/prototype")
local Science = require("__razi_lib__/lib/science")
local SpaceConnection = require("__razi_lib__/lib/space_connection")
local Graph = require("__razi_lib__/lib/technology_graph")
local Collections = require("__razi_lib__/lib/collections")
local Validation = require("__razi_lib__/lib/validation")

test("wrappers retain independent targets", function()
  local alpha = Recipe.get("alpha")
  local beta = Recipe.get("beta")
  alpha:set_energy(2)
  beta:set_energy(7)
  assert(data.raw.recipe.alpha.energy_required == 2)
  assert(data.raw.recipe.beta.energy_required == 7)
end)

test("recipe edits normalize legacy results", function()
  Recipe.get("alpha")
    :upsert_ingredient({ name = "copper-plate", amount = 2 })
    :add_result("plate", 3)
  assert(data.raw.recipe.alpha.result == nil)
  assert(data.raw.recipe.alpha.results[1].name == "gear")
  assert(data.raw.recipe.alpha.results[2].name == "plate")
end)

test("Factorio 2.1 recipe normalization is lossless", function()
  data.raw.recipe.beta.category = "chemistry"
  data.raw.recipe.beta.additional_categories = { "cryogenics" }
  data.raw.recipe.beta.results = {
    { type = "item", name = "plate", amount = 1, probability = 0.25 },
  }
  Recipe.normalize_2_1(data.raw.recipe.beta)
  assert(data.raw.recipe.beta.category == nil)
  assert(data.raw.recipe.beta.categories[1] == "chemistry")
  assert(data.raw.recipe.beta.categories[2] == "cryogenics")
  assert(data.raw.recipe.beta.results[1].probability == nil)
  assert(data.raw.recipe.beta.results[1].independent_probability == 0.25)
end)

test("technology edits are idempotent", function()
  Technology.get("automation")
    :add_prerequisite("logistics")
    :add_prerequisite("logistics")
    :unlock("alpha")
    :unlock("alpha")
    :set_colors("RGB")
  assert(#data.raw.technology.automation.prerequisites == 1)
  assert(#data.raw.technology.automation.effects == 1)
  assert(#data.raw.technology.automation.unit.ingredients == 3)
  assert(Technology.get("automation"):has_prerequisite("logistics"))
  assert(Technology.get("automation"):has_unlock("alpha"))
  assert(Technology.get("automation"):has_pack("chemical-science-pack"))
  assert(Technology.first_existing_name({ "missing", "automation" }) == "automation")
  assert(Technology.has_dependents("logistics"))
end)

test("technology pack upgrades keep the ingredient format", function()
  data.raw.technology.logistics.unit.ingredients = {
    { "automation-science-pack", 1 },
    { name = "logistic-science-pack", amount = 1 },
  }
  Technology.get("logistics")
    :add_pack("automation-science-pack", 3)
    :add_pack("logistic-science-pack", 2)
    :add_pack("automation-science-pack", 2)
  local packs = data.raw.technology.logistics.unit.ingredients
  assert(packs[1][1] == "automation-science-pack" and packs[1][2] == 3 and packs[1].amount == nil)
  assert(packs[2].name == "logistic-science-pack" and packs[2].amount == 2 and packs[2][2] == nil)
end)

test("recipe inspection covers variants", function()
  data.raw.recipe.beta.normal = { ingredients = { { "plate", 2 } } }
  assert(Recipe.exists("beta"))
  assert(Recipe.get("beta"):has_ingredient("plate"))
end)

test("validation reads legacy and difficulty recipe variants without changes",function()
  local recipe={
    type="recipe",name="validation-fixture",result="gear",result_count=2,
    ingredients={{name="iron-plate",amount=1}},
    normal={ingredients={{name="copper-plate",amount=2}},results={{name="plate",amount=3}}},
    expensive={ingredients={{"stone",4}},result="rare-metal",result_count=5},
  }
  local original = table.deepcopy(recipe)
  data.raw.recipe["validation-fixture"]=recipe
  assert(Validation.ingredient("validation-fixture","iron-plate").amount==1)
  assert(Validation.ingredient("validation-fixture","copper-plate").amount==2)
  assert(Validation.ingredient("validation-fixture","stone")[2]==4)
  assert(Validation.result("validation-fixture","gear").amount==2)
  assert(Validation.result("validation-fixture","plate").amount==3)
  assert(Validation.result("validation-fixture","rare-metal").amount==5)
  assert(not pcall(Validation.result,"validation-fixture","missing"))
  if recipe.result ~= original.result or recipe.expensive.result ~= original.expensive.result then
    error("validation mutated the legacy recipe results")
  end
  data.raw.recipe["validation-fixture"]=nil
end)

test("validation rejects duplicate or unnamed entries with useful errors",function()
  assert(Validation.no_duplicate_names({{name="a"},{name="b"}},"products"))
  local ok,msg=pcall(Validation.no_duplicate_names,{{name="a"},{name="a"}},"products")
  assert(not ok and msg:find("duplicate a",1,true))
  ok,msg=pcall(Validation.no_duplicate_names,{{name="a"},{}}, "products")
  assert(not ok and msg:find("without a name",1,true))
end)

test("science helpers compose available packs and labs", function()
  local ingredients = Science.build_ingredients({
    primary_science_packs = { "automation-science-pack", "missing-pack" },
    first_available_science_packs = { "missing-pack", "logistic-science-pack" },
  })
  assert(#ingredients == 2)
  assert(Science.add_pack(ingredients, "automation-science-pack") == false)
  local lab = { inputs = { "automation-science-pack" } }
  assert(Science.add_lab_input(lab, "logistic-science-pack"))
  assert(Science.lab_has_input(lab, "logistic-science-pack"))
end)

test("space connection helpers remove only selected routes", function()
  SpaceConnection.remove_between("vulcanus", "nauvis")
  assert(data.raw["space-connection"]["nauvis-vulcanus"] == nil)
  assert(data.raw["space-connection"]["vulcanus-fulgora"] ~= nil)
  SpaceConnection.remove_except_locations({ "nauvis" })
  assert(next(data.raw["space-connection"]) == nil)
end)

test("generic clones and wrappers remain typed", function()
  local clone = Recipe.get("beta"):clone("gamma"):set_energy(4)
  assert(clone.name == "gamma")
  assert(data.raw.recipe.gamma.energy_required == 4)
  Prototype.get("item", "gear"):clone("gear-copy"):set({ stack_size = 20 })
  assert(data.raw.item["gear-copy"].stack_size == 20)
end)

test("settings helpers preserve false and zero", function()
  settings = { startup = { enabled = { value = false }, count = { value = 0 } } }
  local Settings = require("__razi_lib__/lib/settings")
  assert(Settings.value("enabled", true) == false)
  assert(Settings.value("count", 9) == 0)
end)

test("event registry composes multiple consumers", function()
  local calls = {}
  local script_api = {}
  function script_api.on_event(id, handler) calls.event_id, calls.event = id, handler end
  function script_api.on_nth_tick(id, handler) calls.nth_id, calls.nth = id, handler end
  function script_api.on_init(handler) calls.init = handler end
  function script_api.on_load(handler) calls.load = handler end
  function script_api.on_configuration_changed(handler) calls.changed = handler end
  local Events = require("__razi_lib__/runtime/events")
  local registry = Events.new()
  local total = 0
  registry:on_event(5, function() total = total + 1 end)
  registry:on_event(5, function() total = total + 2 end)
  registry:on_init(function() total = total + 4 end):install(script_api)
  calls.event({})
  calls.init()
  assert(total == 7)
end)

test("storage namespaces isolate defaults", function()
  storage = {}
  local Storage = require("__razi_lib__/runtime/storage")
  local state = Storage.namespace("example", { count = 1 })
  assert(state:update("count", function(value) return value + 2 end) == 3)
  assert(storage.example.count == 3)
end)


test("ordered collection unique preserves first occurrence", function()
  local unique = Collections.unique({"one", "two", "one", "three", "two"})
  assert(table.concat(unique, ",") == "one,two,three")
  local entries = Collections.unique({{name="A",v=1},{name="A",v=2},{name="B",v=3}}, "name")
  assert(#entries == 2 and entries[1].v == 1 and entries[2].name == "B")
end)

test("recipe read-only product inspection includes variants", function()
  assert(Recipe.produces("alpha", "gear"))
  assert(Recipe.produces(data.raw.recipe.beta, "gear") == false)
  assert(Recipe.produces({normal={results={{"rare-item",2}}}}, "rare-item"))
  assert(not Recipe.produces(nil, "rare-item"))
end)

test("iterative technology ancestry tolerates missing nodes and cycles", function()
  local graph = {
    a={prerequisites={"b","missing"}},
    b={prerequisites={"c"}},
    c={prerequisites={"a"}},
    other={prerequisites={}}
  }
  assert(Graph.reaches(graph,"a","c"))
  assert(not Graph.reaches(graph,"a","other"))
  assert(Graph.reaches(graph,"missing","missing"))
  assert(table.concat(Graph.find_cycle(graph), ",") == "a,b,c")
  assert(not Graph.add_prerequisite(graph,"b","a"))
  assert(Graph.add_prerequisite(graph,"other","a"))
  assert(not Graph.add_prerequisite(graph,"a","other"))
end)

test("safe prerequisite insertion and unlock lookup stay idempotent", function()
  local graph = {
    a={prerequisites={}},
    b={prerequisites={"a"},effects={{type="unlock-recipe",recipe="gear"},
      {type="unlock-recipe",recipe="gear"}}},
    c={prerequisites={},effects={{type="unlock-recipe",recipe="gear"}}},
    disabled={enabled=false,effects={{type="unlock-recipe",recipe="gear"}}}
  }
  assert(not Graph.add_prerequisite(graph,"a","b"))
  assert(not Graph.add_prerequisite(graph,"b","a"))
  assert(Graph.add_prerequisite(graph,"c","b"))
  assert(not Graph.add_prerequisite(graph,"c","a"))
  assert(not Graph.add_prerequisite(graph,"c","b"))
  assert(#graph.c.prerequisites == 1)
  local index=Graph.unlock_index(graph)
  assert(table.concat(index.gear,",")=="b,c,disabled")
  assert(Graph.first_unlock(graph,"gear",true)=="b")
  graph.b.hidden=true
  assert(Graph.first_unlock(graph,"gear",true)=="c")
end)

test("deep technology chain avoids recursive stack overflow", function()
  local graph={}
  for i=1,4000 do
    graph["chain-"..i]={prerequisites=i>1 and {"chain-"..(i-1)} or {}}
  end
  assert(Graph.reaches(graph,"chain-4000","chain-1"))
  assert(Graph.find_cycle(graph)==nil)
  graph["chain-1"].prerequisites={"chain-4000"}
  assert(Graph.find_cycle(graph)~=nil)
end)

test("graph prerequisite insertion isolates shared lists and refusals", function()
  local shared = { "graph-parent" }
  local graph = {
    graph_target = { prerequisites = shared },
    graph_neighbor = { prerequisites = shared },
    graph_parent = { prerequisites = {} },
  }
  assert(Graph.add_prerequisite(graph, "graph_target", "graph_parent"))
  assert(#graph.graph_target.prerequisites == 2)
  assert(#graph.graph_neighbor.prerequisites == 1)
  local before = graph.graph_neighbor.prerequisites
  assert(not Graph.add_prerequisite(graph, "graph_target", "graph_parent"))
  local current = graph.graph_neighbor.prerequisites
  assert(rawequal(current, before) and #before == 1)
end)

test("technology prerequisite insertion isolates shared lists", function()
  local shared_prerequisites = { "tech-parent" }
  data.raw.technology.tech_target = { type = "technology", name = "tech_target", prerequisites = shared_prerequisites,
    unit = { count = 1, ingredients = {}, time = 1 } }
  data.raw.technology.tech_neighbor = { type = "technology", name = "tech_neighbor", prerequisites = shared_prerequisites,
    unit = { count = 1, ingredients = {}, time = 1 } }
  Technology.get("tech_target"):add_prerequisite("tech-parent-2")
  assert(#data.raw.technology.tech_neighbor.prerequisites == 1)
end)

test("technology effects distinguish full non-recipe identity and ignore presentation fields", function()
  local shared_effects = {}
  data.raw.technology.effect_target = { type = "technology", name = "effect_target", effects = shared_effects }
  data.raw.technology.effect_neighbor = { type = "technology", name = "effect_neighbor", effects = shared_effects }
  local event = { type = "unlock-space-location", planet = "planet-a", icon = "first.png" }
  Technology.get("effect_target"):add_effect(event)
  assert(#data.raw.technology.effect_neighbor.effects == 0)
  Technology.get("effect_target"):add_effect({ type = "unlock-space-location", planet = "planet-b" })
  Technology.get("effect_target"):add_effect({ type = "unlock-space-location", planet = "planet-a", icon = "second.png", hidden = true })
  assert(#data.raw.technology.effect_target.effects == 2)
  assert(#data.raw.technology.effect_neighbor.effects == 0)
  data.raw.technology.effect_target.effects[3] = { type = "unlock-recipe", recipe = "tech-recipe" }
  Technology.get("effect_target"):add_effect({ type = "unlock-recipe", recipe = "tech-recipe" })
  assert(#data.raw.technology.effect_target.effects == 3)
  local custom_identity = function(candidate) return candidate.planet == "planet-a" end
  Technology.get("effect_target"):add_effect({ type = "unlock-space-location", planet = "planet-c" }, custom_identity)
  assert(#data.raw.technology.effect_target.effects == 3)
end)

test("technology effects retain distinct non-recipe payloads", function()
  data.raw.technology.effect_identity = { type = "technology", name = "effect_identity", effects = {} }
  Technology.get("effect_identity"):add_effect({ type = "unlock-space-location", planet = "identity-a", icon = "first.png" })
  Technology.get("effect_identity"):add_effect({ type = "unlock-space-location", planet = "identity-b" })
  Technology.get("effect_identity"):add_effect({ type = "unlock-space-location", planet = "identity-a", icon = "second.png", hidden = true })
  assert(#data.raw.technology.effect_identity.effects == 2)
end)

test("technology cost edits copy units and remove research triggers", function()
  local shared_unit = { count = 4, ingredients = { { "automation-science-pack", 1 } }, time = 30 }
  for _, name in ipairs({ "cost-a", "cost-b", "cost-c", "cost-d", "cost-e", "cost-f" }) do
    data.raw.technology[name] = { type = "technology", name = name, unit = shared_unit,
      research_trigger = { type = "craft-item", item = "gear" } }
  end
  Technology.get("cost-a"):set_cost(5)
  Technology.get("cost-b"):set_cost_formula("100")
  Technology.get("cost-c"):set_time(60)
  Technology.get("cost-d"):set_packs({ { "automation-science-pack", 2 } })
  Technology.get("cost-e"):set_colors("R")
  Technology.get("cost-f"):add_pack("automation-science-pack", 3)
  for _, name in ipairs({ "cost-a", "cost-b", "cost-c", "cost-d", "cost-e", "cost-f" }) do
    assert(data.raw.technology[name].research_trigger == nil)
  end
  if shared_unit.count ~= 4 or shared_unit.ingredients[1][2] ~= 1 then error("shared technology unit was mutated") end
  assert(data.raw.technology["cost-f"].unit.ingredients[1][2] == 3)
end)

test("technology pack edits isolate shared units", function()
  local shared_unit = { count = 4, ingredients = { { "automation-science-pack", 1 } }, time = 30 }
  data.raw.technology.unit_target = { type = "technology", name = "unit_target", unit = shared_unit }
  data.raw.technology.unit_neighbor = { type = "technology", name = "unit_neighbor", unit = shared_unit }
  Technology.get("unit_target"):add_pack("automation-science-pack", 3)
  assert(shared_unit.ingredients[1][2] == 1 and data.raw.technology.unit_neighbor.unit.ingredients[1][2] == 1)
end)

test("recipe ingredient changes isolate shared lists and records", function()
  local shared_entry = { "shared-iron", 1 }
  local shared_ingredients = { shared_entry }
  data.raw.recipe["recipe-a"] = { type = "recipe", name = "recipe-a", ingredients = shared_ingredients }
  data.raw.recipe["recipe-b"] = { type = "recipe", name = "recipe-b", ingredients = shared_ingredients }
  Recipe.get("recipe-a"):add_ingredient("shared-iron", 2)
  assert(shared_entry[2] == 1 and data.raw.recipe["recipe-b"].ingredients[1][2] == 1)
  local changed = data.raw.recipe["recipe-a"].ingredients[1]
  assert(changed.name == "shared-iron" and changed.type == "item" and changed.amount == 3 and changed[2] == nil)
end)

test("upsert ingredient supplies the default item type", function()
  data.raw.recipe["upsert-default-type"] = { type = "recipe", name = "upsert-default-type", ingredients = {} }
  Recipe.get("upsert-default-type"):upsert_ingredient({ name = "normalized-copper", amount = 2 })
  local entry = data.raw.recipe["upsert-default-type"].ingredients[1]
  assert(entry.type == "item" and entry.name == "normalized-copper" and entry.amount == 2)
end)

test("upsert ingredient isolates shared lists and records", function()
  local shared_entry = { name = "upsert-shared", amount = 1 }
  local shared_ingredients = { shared_entry }
  data.raw.recipe["upsert-target"] = { type = "recipe", name = "upsert-target", ingredients = shared_ingredients }
  data.raw.recipe["upsert-neighbor"] = { type = "recipe", name = "upsert-neighbor", ingredients = shared_ingredients }
  Recipe.get("upsert-target"):upsert_ingredient({ name = "upsert-shared", amount = 3 })
  assert(shared_entry.amount == 1 and data.raw.recipe["upsert-neighbor"].ingredients[1].amount == 1)
  assert(data.raw.recipe["upsert-target"].ingredients[1].amount == 3)
end)

test("add result isolates shared lists", function()
  local shared_results = { { type = "item", name = "shared-product", amount = 1 } }
  data.raw.recipe["recipe-c"] = { type = "recipe", name = "recipe-c", results = shared_results }
  data.raw.recipe["recipe-d"] = { type = "recipe", name = "recipe-d", results = shared_results }
  Recipe.get("recipe-c"):add_result("new-product", 1)
  assert(#data.raw.recipe["recipe-c"].results == 2 and #data.raw.recipe["recipe-d"].results == 1)
end)

test("replace ingredient leaves absent and unrelated difficulty entries alone", function()
  data.raw.recipe.replace_fixture = { type = "recipe", name = "replace_fixture", ingredients = { { "replace-keep", 1 } },
    normal = { ingredients = { { "replace-old", 1 } } },
    expensive = { ingredients = { { "replace-expensive-keep", 1 } } } }
  Recipe.get("replace_fixture"):replace_ingredient("replace-missing", { name = "replace-new", amount = 2 })
  assert(#data.raw.recipe.replace_fixture.ingredients == 1 and data.raw.recipe.replace_fixture.ingredients[1][1] == "replace-keep")
  assert(#data.raw.recipe.replace_fixture.normal.ingredients == 1 and data.raw.recipe.replace_fixture.normal.ingredients[1][1] == "replace-old")
  assert(#data.raw.recipe.replace_fixture.expensive.ingredients == 1 and data.raw.recipe.replace_fixture.expensive.ingredients[1][1] == "replace-expensive-keep")
  Recipe.get("replace_fixture"):replace_ingredient("replace-old", { name = "replace-new", amount = 2 })
  assert(#data.raw.recipe.replace_fixture.ingredients == 1)
  assert(#data.raw.recipe.replace_fixture.expensive.ingredients == 1)
  assert(data.raw.recipe.replace_fixture.normal.ingredients[1].name == "replace-new")
end)

test("unlocking an already unlocked recipe disables it and copies effects", function()
  local shared_effects = { { type = "unlock-recipe", recipe = "unlock-fixture" } }
  data.raw.technology.unlock_target = { type = "technology", name = "unlock_target", effects = shared_effects }
  data.raw.technology.unlock_neighbor = { type = "technology", name = "unlock_neighbor", effects = shared_effects }
  data.raw.recipe["unlock-fixture"] = { type = "recipe", name = "unlock-fixture", enabled = true }
  Recipe.get("unlock-fixture"):unlock_with("unlock_target")
  if data.raw.recipe["unlock-fixture"].enabled ~= false then error("already-unlocked recipe remained enabled") end
  assert(#data.raw.technology.unlock_target.effects == 1 and #data.raw.technology.unlock_neighbor.effects == 1)
  data.raw.recipe["unlock-new"] = { type = "recipe", name = "unlock-new", enabled = true }
  Recipe.get("unlock-new"):unlock_with("unlock_target")
  assert(#data.raw.technology.unlock_target.effects == 2 and #data.raw.technology.unlock_neighbor.effects == 1)
end)

test("unlock insertion isolates shared technology effects", function()
  local shared_effects = {}
  data.raw.technology.unlock_copy_target = { type = "technology", name = "unlock_copy_target", effects = shared_effects }
  data.raw.technology.unlock_copy_neighbor = { type = "technology", name = "unlock_copy_neighbor", effects = shared_effects }
  data.raw.recipe["unlock-copy-fixture"] = { type = "recipe", name = "unlock-copy-fixture", enabled = true }
  Recipe.get("unlock-copy-fixture"):unlock_with("unlock_copy_target")
  assert(#data.raw.technology.unlock_copy_target.effects == 1)
  assert(#data.raw.technology.unlock_copy_neighbor.effects == 0)
end)

test("collections treat false fields as values", function()
  local flags = { { enabled = false } }
  assert(Collections.contains(flags, false, "enabled"))
  Collections.append_unique(flags, { enabled = false }, "enabled")
  assert(#flags == 1)
  assert(Collections.contains({ "plain" }, "plain", "missing"))
end)

test("storage preserves false fallbacks and stored values", function()
  storage = {}
  local state = require("__razi_lib__/runtime/storage").namespace("false-values", {})
  assert(state:get("absent", false) == false)
  assert(state:update("absent-update", function(value) assert(value == false); return value end, false) == false)
  state:set("saved-false", false)
  assert(state:get("saved-false", true) == false)
  assert(state:update("saved-false", function(value) assert(value == false); return value end, true) == false)
end)

test("recipe product inspection filters product type and keeps two argument behavior", function()
  local products = { results = { { type = "fluid", name = "same-name", amount = 1 },
    { type = "item", name = "same-name", amount = 1 }, { name = "legacy-item", amount = 1 } } }
  assert(Recipe.produces(products, "same-name"))
  assert(Recipe.produces(products, "same-name", "item"))
  assert(Recipe.produces(products, "same-name", "fluid"))
  assert(not Recipe.produces({ results = { { type = "fluid", name = "only-fluid" } } }, "only-fluid", "item"))
  assert(Recipe.produces({ result = "legacy-result" }, "legacy-result", "item"))
end)

test("science recipe discovery skips fluids sharing item names", function()
  data.raw.fluid = { gear = { type = "fluid", name = "gear", base_color = { r = 0, g = 0, b = 0 },
    flow_color = { r = 0, g = 0, b = 0 }, default_temperature = 15 } }
  data.raw.recipe["science-fluid-fixture"] = { type = "recipe", name = "science-fluid-fixture", ingredients = {
    { type = "fluid", name = "gear", amount = 1 } } }
  local found = Science.collect_from_recipes({ "science-fluid-fixture" })
  assert(#found == 0)
end)

test("recipe freshness normalization copies shared product lists", function()
  local shared_results = { { type = "item", name = "fresh-product", amount = 1 } }
  local fresh = { type = "recipe", name = "fresh-fixture", results = shared_results, result_is_always_fresh = true }
  local ordinary = { type = "recipe", name = "ordinary-fixture", results = shared_results, result_is_always_fresh = false }
  Recipe.normalize_2_1(fresh)
  Recipe.normalize_2_1(ordinary)
  assert(fresh.results[1].always_fresh == true)
  assert(ordinary.results[1].always_fresh == false)
  assert(shared_results[1].always_fresh == nil)
end)

test("recipe freshness normalization leaves absent results absent", function()
  local recipe = { type = "recipe", name = "freshness-without-results", result_is_always_fresh = true }
  Recipe.normalize_2_1(recipe)
  assert(recipe.results == nil)
end)

test("copying sparse prototype lists preserves entries", function()
  local sparse_ingredients = { "sparse-a", [3] = "sparse-c", [4] = "sparse-d" }
  data.raw.recipe["sparse-recipe"] = { type = "recipe", name = "sparse-recipe", ingredients = sparse_ingredients }
  Recipe.get("sparse-recipe"):upsert_ingredient({ name = "sparse-new", amount = 1 })
  assert(data.raw.recipe["sparse-recipe"].ingredients[1] == "sparse-a")
  assert(data.raw.recipe["sparse-recipe"].ingredients[3] == "sparse-c")
  assert(data.raw.recipe["sparse-recipe"].ingredients[4] == "sparse-d")

  local technology_list = { "sparse-a", [3] = "sparse-c", [4] = "sparse-d" }
  local technologies = {
    sparse_target = { prerequisites = technology_list },
    sparse_parent = { prerequisites = {} },
  }
  assert(Graph.add_prerequisite(technologies, "sparse_target", "sparse_parent"))
  assert(technologies.sparse_target.prerequisites[1] == "sparse-a")
  if technologies.sparse_target.prerequisites[3] ~= "sparse-c" then error("graph copy lost sparse index 3") end
  if technologies.sparse_target.prerequisites[4] ~= "sparse-d" then error("graph copy lost sparse index 4") end

  data.raw.technology.sparse_technology = { type = "technology", name = "sparse_technology",
    prerequisites = { "sparse-a", [3] = "sparse-c", [4] = "sparse-d" } }
  Technology.get("sparse_technology"):add_prerequisite("sparse-new")
  assert(data.raw.technology.sparse_technology.prerequisites[1] == "sparse-a")
  assert(data.raw.technology.sparse_technology.prerequisites[3] == "sparse-c")
  assert(data.raw.technology.sparse_technology.prerequisites[4] == "sparse-d")
end)

io.write(("RAZI Library: %d tests passed\n"):format(passed))
