# SHADOW Technical Acceptance Package
## Core safety-verification mechanism — engineering review draft

**Repository baseline reviewed:** `tanu/app-shell`  
**Scope:** technical consistency, preliminary prior-art mapping, and deterministic acceptance tests  
**Status:** design/validation package only; not a patentability opinion and not evidence that proposed behaviour is implemented.

---

## 1. Executive summary

The current inspected implementation contains competing explanations, likelihood updates, sequential elimination, a verification prompt, GPS observations, and an explicit SOS route. It does **not yet match** the proposed core invention in several material respects:

1. A verification timeout currently escalates as if verification were not confirmed.
2. A separate missed-check-in timer in `SafetyService` can directly activate SOS.
3. The safety enum has `safe`, `caution`, `highRisk`, and `critical`, but no explicit `unknown`.
4. Observations expose per-hypothesis likelihoods, but not the proposed four-way classification contract.
5. The inspected files show no durable persistence/resumption of a verification instance.
6. Location-provider errors and null fixes are silently skipped rather than represented as an explicit `UNAVAILABLE` observation.
7. The location corridor is a straight-line cross-track corridor, not a road-network route matcher.

**Important:** this package does not change runtime code. The current safety policy should not be changed by simply suppressing SOS: the product owner must first approve how non-response, loss of evidence, and explicit SOS should behave. Explicit user SOS must remain available independently of the ordinary evidence gate.

## 2. Code-to-invention mapping

| Proposed mechanism | Evidence in inspected source | Current assessment | Required work |
|---|---|---|---|
| Competing hypotheses | `anomaly_engine.dart`: seeded normal, route deviation, abnormal stop, missed check-in, explicit SOS explanations | Partially implemented | Document hypothesis definitions and calibration basis |
| Hypothesis-specific expected observations | `AnomalyObservation.likelihoodFor(ExplanationId)` in `anomaly_models.dart` | Likelihood function exists; no explicit expected-observation set/contract | Define versioned expectation rules per hypothesis |
| Four-way evidence class | No `SUPPORTS/CONTRADICTS/INCONCLUSIVE/UNAVAILABLE` type in inspected model | Missing | Add explicit classification result and tests |
| Independent commitment gate | `_shouldAdvance` uses confirmation count and normalized credibility | Partial, but semantics differ from proposed gate | Specify allowable transitions and evidence coverage; test gate independently |
| Explicit UNKNOWN state | `SafetyLevel` lacks `unknown` | Missing | Add state and define transitions, UI, persistence and fail-safe behavior |
| Same-instance recovery | Engine state/history/timer are in memory in inspected file | Not demonstrated | Persist verification ID, state snapshot, evidence, sequence position and rule version atomically |
| Duplicate/out-of-order handling | No observation IDs or sequence handling shown in inspected model | Not demonstrated | Add idempotency and ordering policy |
| Explicit SOS bypass | `ExplicitSosObservation` invokes `_forceCritical` | Present in inspected engine | Preserve as a separate, high-priority user action |
| Missed check-in | `SafetyService._onGraceExpired` schedules an eight-second timer then calls `SosService.activateSOS` | Separate auto-SOS path bypasses the proposed common gate | Reconcile policy before claiming gate is authoritative |
| GPS unavailable | `LocationMonitor.poll` returns on exception/null | No explicit unavailable evidence | Emit a typed unavailable observation, with freshness/quality metadata |
| Road-route deviation | Great-circle cross-track distance from origin to destination | Straight-line corridor only | Either describe accurately or implement/test road-route matching separately |

### Files inspected
- `shadow_app/lib/features/safety/anomaly/anomaly_engine.dart`
- `shadow_app/lib/features/safety/anomaly/anomaly_models.dart`
- `shadow_app/lib/features/safety/anomaly/location_monitor.dart`
- `shadow_app/lib/features/safety/safety_service.dart`

This is a limited source inspection. No test suite, end-to-end run, background execution, battery behavior, SMS/SOS delivery, or physical-device behavior was validated in this review.

## 3. Proposed target state contract

The following is a **proposed specification for review**, not a description of current code.

### States
- **SAFE** — available evidence meets the defined safe-state rule for the current verification window.
- **VERIFYING** — one or more hypotheses remain under evaluation and evidence collection is in progress.
- **UNKNOWN** — evidence is insufficient, stale, unavailable, inconsistent, or recovery validation failed. UNKNOWN is not equivalent to SAFE or EMERGENCY.
- **EMERGENCY** — the approved commitment rule is satisfied, or an explicit SOS action is received.

### Non-negotiable invariants
1. A single route deviation does not by itself establish EMERGENCY.
2. Missing, stale, duplicate, corrupt, or unavailable evidence is never silently counted as support for SAFE or EMERGENCY.
3. A missed check-in alone does not satisfy the proposed evidence commitment gate. Any separate automatic response to non-response must be an explicit product-safety policy, independently specified and reviewed; it must not be hidden in a timeout callback.
4. Explicit user SOS bypasses the ordinary inference gate and remains available if the verification record is missing or corrupt.
5. Every observation is evaluated separately against each live hypothesis and receives an explicit classification.
6. Replaying the same observation ID within the same verification instance must not apply its evidence effect twice.
7. Recovery restores the same verification ID and rule version; it must not silently create a fresh verification instance.
8. Evidence older than its defined validity window is marked expired/unavailable, not treated as current.
9. A state transition must record its reason, supporting evidence IDs, rule version, and timestamp.
10. Thresholds and evidence rules are versioned and justified; example values are not considered safety-validated by being present in code.

### Evidence classification contract
For each observation × hypothesis pair:
- **SUPPORTS:** observation satisfies a defined expected condition for that hypothesis.
- **CONTRADICTS:** valid, sufficiently reliable observation conflicts with a defined expected condition.
- **INCONCLUSIVE:** valid observation does not distinguish the hypotheses adequately.
- **UNAVAILABLE:** no usable observation exists for the window, or source quality/freshness/validation fails.

The classifier must return both the classification and the rule/reason code. Do not infer classification only from arbitrary likelihood cut-offs without documenting the mapping.

## 4. Proposed transition table

| Current state | Event/condition | Target state | Required guard |
|---|---|---|---|
| SAFE | Initial journey anomaly | VERIFYING | Create unique verification ID; capture baseline and rule version |
| VERIFYING | Evidence remains ambiguous | VERIFYING | Continue collecting; no emergency solely from elapsed time |
| VERIFYING | Required evidence missing/stale | UNKNOWN | Record unavailable reasons and retry/expiry policy |
| VERIFYING | Safe-state rule satisfied with adequate evidence coverage | SAFE | Store evidence IDs and rule version |
| VERIFYING | Emergency commitment rule satisfied | EMERGENCY | Gate evaluates evidence coverage and per-hypothesis outcomes |
| Any state | Explicit SOS | EMERGENCY | Bypass ordinary gate; record explicit trigger |
| VERIFYING | App restart/crash | Restored VERIFYING or UNKNOWN | Restore same ID; validate snapshot; replay idempotently |
| Any non-emergency state | Corrupt/inconsistent saved snapshot | UNKNOWN | Do not claim SAFE; preserve direct SOS |
| EMERGENCY | User/authorized resolution | Product-defined | Requires separately specified resolution policy and audit record |

The exact evidence coverage rule, emergency commitment rule, retry schedule, and resolution policy are intentionally left for explicit engineering/product approval rather than invented here.

## 5. Observation and persistence contract

Each observation record should contain, at minimum:

- `observationId` — globally unique or unique within a verification instance
- `verificationId`
- `sequenceNumber`
- `observedAt` and `receivedAt`
- `observationType`, typed value, source, and source-quality metadata
- freshness/expiry deadline
- per-hypothesis classification and reason/rule ID
- model/rule version
- processing status and integrity/version marker

Persist a consistent verification snapshot containing:
- verification ID and start time;
- current safety state and verification target;
- hypothesis states, evidence records and coverage;
- next expected sequence / last processed observation IDs;
- rule version and expiry policy;
- pending side effects/outbox items, where required to avoid duplicate SOS/contact notifications.

Use an atomic transaction or equivalent consistency strategy. A crash between evidence update and persistence must not leave a partially updated state. Replaying a stored observation must be idempotent. For side effects such as SOS, use a unique event ID and explicit delivery state to reduce duplicate dispatch; do not claim exactly-once delivery unless the delivery system supports it.

## 6. Deterministic acceptance test matrix

These tests define intended future behavior. They have **not been run** and are not yet implemented as automated tests.

| ID | Setup / input | Expected assertion |
|---|---|---|
| T01 Single deviation | Start SAFE; ingest one valid off-route observation | State is not EMERGENCY from this event alone; verification may start |
| T02 Ambiguous detour | Off-route observation followed by evidence consistent with a legitimate stop | Remains VERIFYING or UNKNOWN until a specified rule resolves it |
| T03 GPS unavailable | Provider throws or returns null for a required observation window | Explicit UNAVAILABLE classification; no implicit safe/danger inference |
| T04 Per-hypothesis classification | Same observation has different expected meaning for normal travel and abnormal stop | Each hypothesis gets an independently computed classification and reason |
| T05 Non-response | Verification timer expires without a response | Ordinary commitment gate is not considered satisfied by timeout alone; behavior follows separately approved policy |
| T06 Explicit SOS | Receive explicit SOS while SAFE, VERIFYING, UNKNOWN, or manual override active | Emergency path activates without ordinary gate; event recorded once |
| T07 Duplicate event | Ingest same observation ID twice | Second ingest does not change evidence counts/state a second time |
| T08 Out-of-order event | Sequence 12 arrives before 11 | Buffer/reorder or mark according to documented policy; no nondeterministic update |
| T09 Crash after evidence update | Simulate interruption at persistence boundary | Restore consistent state; same verification ID; no duplicate evidence |
| T10 Expired observation | Replay observation past expiry | Classification is UNAVAILABLE/expired; cannot satisfy current commitment |
| T11 Corrupt snapshot | Alter schema/version/checksum or remove required field | Restore fails safely to UNKNOWN or documented recovery path; direct SOS remains available |
| T12 Contradictory evidence | Leading hypothesis receives valid contradictory evidence | Posterior/classification and gate are recomputed by documented rules |
| T13 Rule-version change | Restart with a newer rule version than the stored instance | Existing instance uses pinned version or explicit migration; no silent semantic change |
| T14 Duplicate SOS side effect | Crash/retry around SOS dispatch | Deduplication policy prevents unintended repeated dispatch where supported; delivery limitations documented |
| T15 Low-quality GPS | Large accuracy radius / stale fix / impossible jump | Observation rejected or marked unavailable under a defined quality policy |
| T16 Timer race | User answers at the same time as timeout callback | Exactly one serialized outcome wins; no double transition or duplicate SOS |

### Test implementation notes
- Use a fake clock/timer; do not wait for real timeouts in unit tests.
- Inject the location provider and persistence layer.
- Use fixed observations and explicit rule versions.
- Assert state, evidence classification, processed IDs, verification ID, persisted snapshot, and SOS side-effect count.
- Include restart tests using a temporary database or in-memory persistence implementation.
- Separate unit tests from integration/device tests for permissions, background execution, notifications, SMS, network loss, and battery shutdown.
- A test is not a safety certification. Human review and adversarial scenario testing remain necessary.

## 7. Preliminary prior-art comparison

This is a screening table, not a legal opinion. Dates and claim scope should be verified against official patent records and full prosecution histories before filing.

| Reference | Relevant disclosure | Implication for SHADOW |
|---|---|---|
| US 2019/0110181 A1, “A Method and an Apparatus for Controlling an Emergency Communication” | Behaviour deviation, confirmation request, emergency signal after no confirmation | Broad deviation + check-in + timeout escalation is crowded |
| EP 3 433 839 A1, emergency communication control | Expected-behaviour deviation and emergency communication after unanswered confirmation | Similar broad route/behavior verification flow |
| US 10,573,184 B1, “Monitoring security threat during travel” | Route deviation, alarm, no acknowledgement, third-party notification | Direct overlap risk for broad route deviation + non-response escalation |
| AU 2021101816 A4, Aegis journey/location safety app | Journey tracking, route deviation, welfare checks and escalation | Broad personal-safety journey features are known |
| US 10,249,173 B2, “Monitoring systems and methods for personal safety” | Sensor inputs used to determine emergency condition | General sensor-based safety determination is known |
| EP 3284930 A1, gas turbine leak detection | Expected versus observed conditions in a different technical field | Generic expected/observed comparison is not itself a strong distinction |
| US 9,740,562 B2, checkpointing/restoring program state | General persistence and recovery of interrupted execution | Generic checkpointing alone is not a strong distinction |
| US 2024/0160645 A1, security and safety tracking | Safety risk thresholds and geographic overlays | Broad safety-map/risk threshold features are known |

### Candidate distinction to test against the full claims
The strongest candidate is not simply “AI safety monitoring” or “route deviation detection.” It is the *specific technical interaction* of:
1. hypothesis-specific expected-observation evaluation and explicit per-hypothesis evidence classification;
2. a separate commitment gate that distinguishes SAFE, VERIFYING, UNKNOWN, and EMERGENCY and cannot treat missing evidence/non-response alone as sufficient evidence;
3. resumption of the same verification instance with validated, ordered, deduplicated observations and consistent evidence state.

This combination is **not proven novel or inventive by this screening**. Obviousness/inventive-step analysis may consider combinations of references even if no single reference discloses every element.

### Public-source links for verification
- US 2019/0110181 A1: https://patents.justia.com/patent/20190110181
- EP 3 433 839 A1: https://patents.google.com/patent/EP3433839A1/en
- US 10,573,184 B1: https://patents.google.com/patent/US10573184B1/en
- AU 2021101816 A4: https://patents.google.com/patent/AU2021101816A4/en
- US 10,249,173 B2: https://patents.justia.com/patent/10249173
- EP 3284930 A1: https://patents.google.com/patent/EP3284930A1/en
- US 9,740,562 B2: https://patents.google.com/patent/US9740562B2/en
- US 2024/0160645 A1: https://patents.google.com/patent/US20240160645A1/en

## 8. Implementation backlog and acceptance criteria

### P0 — safety policy decision
- Approve intended behavior for non-response and no-data conditions.
- Reconcile `AnomalyEngine` timeout escalation with `SafetyService` direct auto-SOS path.
- Document explicit SOS exception and user-facing warnings.
- Acceptance: one documented source of truth for automatic escalation; tests prove timeout alone does not satisfy the proposed commitment gate.

### P1 — evidence model
- Add typed classification result and reason codes.
- Add freshness, quality, observation IDs, sequence numbers, and rule version.
- Add explicit UNKNOWN state.
- Acceptance: T03, T04, T07, T08, T10, T12 and T15 pass.

### P2 — durable same-instance recovery
- Persist verification snapshots and evidence transactionally.
- Add validation, versioning, expiry, deduplication, and deterministic replay.
- Acceptance: T09, T11, T13 and T16 pass.

### P3 — validation and documentation
- Add unit, integration, restart, and adversarial tests.
- Record threshold rationale and calibration evidence.
- Update claims and specification only after code behavior and test results are confirmed.
- Acceptance: CI output is saved, each claim-to-code statement is evidence-backed, and planned features are labeled as proposed.

## 9. Patent claim-to-code discipline

Do not write “the app implements” for features that exist only in the proposed design. Use three statuses in working documents:
- **Implemented and inspected** — visible in source; still requires tests.
- **Partially implemented** — related logic exists but the claimed behavior is not fully met.
- **Proposed / unverified** — design only, not confirmed in source.

The patent agent should review the claim wording and full prior art. This engineering package is intended to make that review more precise, not replace it.
