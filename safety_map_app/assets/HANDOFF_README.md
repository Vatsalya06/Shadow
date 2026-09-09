# Person 3 Handoff — Crime Risk Model & Offline Risk Grid

Delivered from **Person 1 (Crime Data & ML Model)** for integration into the SHADOW Flutter app.

## Files

| File | Purpose |
| --- | --- |
| `shadow_risk_model.tflite` | On-device risk classifier (2 KB). Input: 37-dim feature vector, output: 4-class probabilities `[Critical, High, Low, Medium]` in class-index order. **Scaling is already baked in** — feed raw features (see spec below). |
| `risk_grid.json` | **Primary offline lookup for the 29 modeled cities**. Pre-computed risk level per grid cell × hour × day-of-week from the champion model. |
| `risk_interpolator.json` | **Offline lookup for ANY other location** (unseen cities/areas). IDW over the 29-cell grid: returns risk score + level + distance-based confidence (full inside ~15 km of a modeled city, decaying to 0 at 150 km+). Math: `scripts/risk_interpolator.py`. |
| `historical_risk_grid.json` | Offline safety heatmap from **REAL multi-year NCRB district data (2017–2022)** — state-level reference cells, time-invariant geographic baseline. |
| `labels.json` | Feature layout, class names and device-facing usage spec. |
| `feature_names.json` | Order of the 37 model input features. |

## Feature vector (37 dims, order = `feature_names.json`)

```
[0] hour                 (0-23)
[1] day_of_week          (0=Monday .. 6=Sunday)
[2] sin(2*pi*hour/24)
[3] cos(2*pi*hour/24)
[4] sin(2*pi*dow/7)
[5] cos(2*pi*dow/7)
[6] latitude / 40
[7] (longitude + 70) / 50
[8..36] one-hot of the grid cell (index from cell list in feature_names.json)
```

### Grid cells covered (timestamp mode)
Login at the cell list in `feature_names.json` or the `cells` map in `risk_grid.json`.
Cells are `"<lat>_<lon>"` rounded to 2 decimals, e.g. `"12.97_77.59"` = Bengaluru.
For grid-cell index, use the position in the cell list from `feature_names.json`.

### risk_grid.json lookup (recommended default path)
```json
{ "cells": {
   "12.97_77.59": {
      "lat": 12.9716, "lon": 77.5946, "city": "Bangalore",
      "modal_level": 0,
      "by_time": [ { "hour": 0, "levels": [lvl for dow 0..6], "probs": [...] },
                   ... 24 entries ... ] } } }
```
`level` codes: `0=Critical, 1=High, 2=Low, 3=Medium` (see `classes` in `labels.json`).
Given a journey point (lat, lon) → nearest cell → `by_time[hour].levels[day_of_week]` gives the risk level.

### risk_interpolator.json (any other point)
```json
{ "power": 2, "n_neighbors": 8, "max_radius_km": 900,
  "level_keys": ["Low","Medium","High","Critical"],
  "level_thresholds": {"q25": .., "q50": .., "q75": ..},
  "cells": [ { "grid_cell": "...", "city": "Bangalore", "lat": .., "lon": ..,
               "scores": [168 floats, index = hour*7 + dow], "levels": [168 ints] }, ... ] }
```
Dart math (mirrors `scripts/risk_interpolator.py`):
```
dist(lat1,lon1,lat2,lon2) = 2*6371*asin(sqrt( sin(dlat/2)^2
                             + cos(lat1)*cos(lat2)*sin(dlon/2)^2 ))   // radians
w_i = 1 / (dist_km^2 + 1e-3)          // take the 8 nearest cells within 900 km
score = (sum w_i * cell.scores[hour*7+dow]) / (sum w_i)
level = band(score, q25/q50/q75)      // Low < q25 < Medium < q50 < High < q75 < Critical
confidence = max(0, 1 - nearest_dist_km / 150)
```
Surfaces `confidence` to the UI ("estimated from nearby cities", not a city-center number).

## Training notes
- Champion: **Logistic Regression**, stratified 10-fold CV accuracy **0.650**, macro-F1 **0.650**.
- TFLite model is the champion's exact weights in a softmax layer (scaler baked in); verified equals sklearn outputs within 1e-4.
- Spatial holdout is ~chance (0.208) and IDW interpolation ~majority-baseline (0.241): both are documented, honest ceilings with the current *uniform* benchmark — the real multi-year NCRB heatmap is the geographically meaningful baseline.
- Full methodology and metrics: `reports/methodology.md`.

## Suggested app integration
1. Largest risk: precompute journey-route risk by summing `modal_level`/probabilities along candidate routes using `risk_grid.json` (fast, offline).
2. Live risk at current point during the journey: nearest-cell lookup in `risk_grid.json`; for any non-covered point use `risk_interpolator.json` and show its `confidence`.
3. Offline heatmap view: use `historical_risk_grid.json` (real NCRB 2017-2022, state level).