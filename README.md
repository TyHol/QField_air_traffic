# QField Air Traffic

A [QField](https://qfield.org) plugin that shows live aircraft on the map from free ADS-B data: by default the six Irish Coast Guard helicopters, or all aircraft, or just the ones you filter for.

> **Not for operational use.** This is an informal overlay. Coverage depends on volunteer receivers, and low-flying aircraft (in valleys, say) often drop out. The plugin is not made, endorsed or supported by the Irish Coast Guard, adsb.fi or adsb.lol.

- **Aircraft in the visible map area**, labelled with callsign (or registration) and altitude, with icons for helicopters, small, medium and large planes and ground vehicles that point the way they are heading.
- **Irish Coast Guard helicopters** (the AW189s EI-IRD, IRG, IRO, IRR, IRS and IRT) are red and white, and show their distance from you (from the map centre without a GPS fix). Updates
  come faster while one is within 15 km: the closer, the faster, down to every 5 s.
- **Tap an aircraft** for its details and the track it has flown. Tap anywhere else on the map to close them.
- **Old positions grey out** when an aircraft hasn't been updated for a while (60 s by default).

Latest release: **[v0.1.0](https://github.com/TyHol/QField_air_traffic/releases/latest)**

---

## Install
<img width="150" height="150" alt="QR code for the v0.1.0 install link" src="install_qr_qfield_air_traffic-v0.1.0.png" />

**From a link**: in QField open **Settings → Plugins → Install plugin from URL** and paste:

```
https://github.com/TyHol/QField_air_traffic/releases/download/v0.1.0/QField_air_traffic-v0.1.0.zip
```

**From a file**: download `QField_air_traffic-v0.1.0.zip` from the [release page](https://github.com/TyHol/QField_air_traffic/releases/latest) and unzip it into QField's `plugins/QField_air_traffic` folder (on Windows: `Documents\QField Documents\QField\plugins\`).

## Using it

- **Tap the helicopter button** on the map to start or stop tracking. It takes the colour of what it shows
  while tracking, and is grey while stopped.
- **Long-press it** to choose what to show (*Coast Guard helicopters*, *All aircraft* or *Filtered aircraft*) or to open *Settings…*. The settings are also in QField's **Settings → Plugins** list, under the cog next to *QField Air Traffic*.

Only aircraft in the visible map area (plus a small margin) are fetched, so zoom out to see more.

### Settings
| Setting | What it does |
|---|---|
| Tracking active, Show canvas button, Start tracking when QField opens | General on / off switches. |
| Filtered aircraft | Registration starts with (e.g. `EI-`), callsign starts with (e.g. `RSC`), or ICAO hex code. Separate several with commas; an aircraft is shown if it matches any of them. |
| Altitude, Speed | Feet or metres; knots or km/h. |
| Update every | 30 s by default (5–300 s). Faster near a Coast Guard helicopter, as above. |
| Grey out after | Seconds without an update before an aircraft is greyed out. |
| Data source | See below. |

## Data sources

| Source | Terms |
|---|---|
| **[adsb.fi](https://adsb.fi)** (default) | Free, no key, no daily limit. Personal, non-commercial use only, and the map credits adsb.fi. adsb.fi briefly blocks devices whose requests keep failing, so the plugin pauses for 5 minutes after a rejected request. |
| **[adsb.lol](https://adsb.lol)** | 500 requests a day per internet connection without a key, shared by every device on it; a free key gives 1,000 a day. Data licensed [ODbL](https://opendatacommons.org/licenses/odbl/). The flown track of a tapped aircraft always comes from adsb.lol (one request per tap). |
| **Custom URL** | Any ADSBExchange v2-compatible API: a base URL ending in `/v2`. |

The optional adsb.lol API key is sent to adsb.lol only, and is stored unencrypted in QField's settings.

## Licence

GPL-2.0-or-later: see [LICENSE](LICENSE).
