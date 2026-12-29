# Provider account compatibility

- Keep `Vendor` / `ProviderID` for adapter selection and brand. `ProviderAccountID` keys local observations, polling, preferences and reconnects. The original slot retains the vendor's existing settings and WebKit UUID. New slots use opaque UUIDs and get distinct persistent WebKit stores.
- Native sign-in and collection for an extra slot must use that slot end to end. CLI adapters that read a single external CLI profile remain bound to the original slot until they support explicit profile selection. Never copy cookies or claim that one CLI observation belongs to two accounts.
- Versions of the Mac and companion that read only quota v1 get at most one legacy row per vendor. An optional extension carries the additional normalized rows and pool membership through the same outbox and private CloudKit record. When several Macs publish a vendor, the companion keeps their original slots distinct and remembers which Mac owned the old vendor-only preferences. Do not publish credentials, account addresses, organization identifiers or user-entered account nicknames.
- Billing relationships require an explicit pool ID. An explicit pool UUID can link different providers when they are proven to draw on the same allowance. Independent slots stay independent even if they show the same plan, quota or reset. Claude Duet continues to describe the original Claude pool and its separate promotional credit.
- Removal and sign-out must target a single slot, invalidate its pending work and leave other slots and their preferences intact. An expired or failing slot's last-known data can only come from the same slot.
- Live Grok, physical devices and installation belong to AGY. Coordinate provider-file integration on the tested handoff branch before signing or installing.


The collector publishes account quota and reset windows, while the companion independently stores account tracking, ring colors, and user-enabled notification choices. Update the collector, sync helper, and companion together before validating CloudKit. Older helpers re-encode the v1 projection and may omit the additional-account extension.
