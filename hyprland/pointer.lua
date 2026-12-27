-- Shared pointing devices: no pointer acceleration.
hl.config({
    input = {
        accel_profile = 'flat',
    },
})

-- Chrome scrolls much further than Firefox for the same touchpad swipe. Slow
-- down the touchpad in Chrome and its web apps only; mouse wheels are unaffected.
hl.window_rule({
  match = { class = '^(google-chrome|chrome-.*)$' },
  scroll_touchpad = 0.22,
})
