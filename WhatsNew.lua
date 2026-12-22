local addonName, addon = ...

-- What's new: the few lines a player who had Mapzeroth before is shown once, after updating to a release with an
-- entry here (UI/Guide.lua). Newest first. Only releases worth a box get one; CHANGELOG-Forever.md and CHANGELOG-Retail.md stay the full lists.
--   forever, modern   the release's version in that game; left out, that game doesn't show the entry
--   lines             locale keys (Locales_UI.lua and every locale file), one short line each
--   stops             (optional) guided tour stops "Show me" runs (UI/GuideStops.lua); "intro" is the whole tour

addon.WHATS_NEW = {
    { forever = "2.1.0", lines = { "NEWS_OFFROAD", "NEWS_COLORS" } },
    { forever = "2.0.0", lines = { "NEWS_GROUND", "NEWS_GUIDE" }, stops = { "intro" } },
    { modern = "2.7.0", lines = { "NEWS_GUIDE" }, stops = { "intro" } },
}
