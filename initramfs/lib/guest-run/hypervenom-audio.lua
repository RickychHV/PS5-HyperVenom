-- Lent by PS5-HyperVenom (WirePlumber 0.4). A PlayStation gamepad on a cable is
-- also a sound card: give it less priority than the TV.
table.insert(alsa_monitor.rules, {
  matches = { { { "node.name", "matches", "alsa_output.usb-Sony_Interactive_Entertainment_*Controller*" } } },
  apply_properties = { ["priority.driver"] = 400, ["priority.session"] = 400 },
})
-- vds does not apply the volume that the system asks for: PipeWire has to do it.
table.insert(alsa_monitor.rules, {
  matches = { { { "device.name", "matches", "alsa_card.usb-Sony_Interactive_Entertainment_*Controller*" } } },
  apply_properties = { ["api.alsa.soft-mixer"] = true },
})
-- A wireless gamepad has a sound card only while its headphones are plugged in (see
-- headphones() in ui/hvui.c): then the sound goes to them, before the TV.
table.insert(alsa_monitor.rules, {
  matches = { { { "node.name", "matches", "alsa_output.usb-Sony_Interactive_Entertainment_*Controller*" },
                { "alsa.long_card_name", "matches", "*vds_hcd*" } } },
  apply_properties = { ["priority.driver"] = 1500, ["priority.session"] = 1500 },
})
-- Headphones plugged into a wireless gamepad take the sound.
load_script("/run/hypervenom-headphones.lua")
