-- Lent by PS5-HyperVenom (WirePlumber 0.4 and 0.5). The sound card of a wireless DualSense
-- appears when headphones are plugged into it: the sound goes to them then, even if the
-- user had chosen the TV before. A choice made later is respected until the next time.
local metadatas = ObjectManager { Interest { type = "metadata", Constraint { "metadata.name", "=", "default" } } }
local sinks = ObjectManager {
  Interest { type = "node",
    Constraint { "media.class", "=", "Audio/Sink", type = "pw-global" },
    Constraint { "alsa.long_card_name", "#", "*vds_hcd*", type = "pw" } }
}
local function choose ()
  local metadata = metadatas:lookup ()
  local node = sinks:lookup ()
  if metadata and node then
    metadata:set (0, "default.configured.audio.sink", "Spa:String:JSON",
      '{ "name": "' .. node.properties["node.name"] .. '" }')
  end
end
sinks:connect ("object-added", choose)
metadatas:connect ("object-added", choose)
metadatas:activate ()
sinks:activate ()
