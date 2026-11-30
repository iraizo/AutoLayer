# AutoLayer - WoW Layering Community Addon

AutoLayer automates layer-switching invites for World of Warcraft Classic Era, Burning Crusade Classic and WoW Forever (Camelot).

## Features

- Configurable invite triggers, blacklist, ignored prefixes, and channel filters
- Whisper notifications with customizable templates
- Layer Hopper GUI and `/autolayer req [layers]`
- Group-capacity checks, including pending invites
- Leader and raid-assistant permission checks
- Manual auto-kick queue for offline or oldest group members
- Optional party sounds and system-message suppression
- Same-zone layer filtering on WoW Forever, with an optional fallback that leaves wrong-zone groups
- Restricted-realm request delivery through the chat box on WoW Forever
- Host pause gates, 1-second invite spacing, and a persisted 6-invites/10-minute cap (on by default) on restricted realms
- Post-join same-layer notices and optional auto-leave after a confirmed layer change on WoW Forever
- Read-only creature-GUID raw layer sample and shard-transfer telemetry in `/autolayer status` (NovaWorldBuffs reports no layer number on Forever)
- Optional loot-method and threshold overrides

## Slash Commands

- `/autolayer`: Open settings
- `/autolayer hop`: Open the Layer Hopper window
- `/autolayer status`: Show addon, layer, zone/segment, channel, and queue status
- `/autolayer stats`: Show lifetime and session statistics
- `/autolayer req [layers]`: Request specific layers, or all layers except the current one
