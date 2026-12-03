# Smart cart: from an Academy prototype to a bounded reference implementation

## Status at a glance

| | |
|---|---|
| Upstream | `soulsiciety/ada_ch4_iot`, Apple Developer Academy CH4 IoT project, iPad cart + iPhone companion |
| This branch | `feat/reference-implementation`, 37 commits, 44 files, +7892 / -690 against upstream `59d45d2` |
| Automated evidence | 118 Swift Testing cases in `SharedLogic`, both app targets build clean on iOS 27 simulators |
| Command channel | Phone sends commands, cart applies and answers, reviewed and approved; no phone UI drives it yet |
| Hardware evidence | **none** |
| Verdict | Foundation is defensible. It is not a product, and it has not run on two devices |

The most important sentence in this document is the one above about hardware. Everything here is verified by compilers, unit tests, fault-injection tests and code review. Nothing is verified by a camera, a Wi-Fi link, a Keychain across relaunch, or a thermal envelope. Read the rest with that in mind.

## The starting point

The prototype worked as a demo and failed as a system. Concretely, from upstream:

- **The two devices disagreed about the payload.** `CartServer.broadcast` sent a `CartPacket`, `CompanionClient.receiveLoop` decoded a `GroceryItem`.
- **There was no framing contract.** Phone to cart used newline-delimited JSON, cart to phone sent bare JSON per write. TCP splits and coalesces, so both directions could lose messages.
- **Discovery was treated as authentication.** A permanent cart id in a QR code, a Bonjour name match, plain TCP, no confirmation.
- **Three authorities for one cart.** `expectedItems` and `verifiedCart` dictionaries in `CartManager`, SwiftData rows written separately, and the camera deciding that a newly seen label meant an item had entered the cart.
- **Connectivity and navigation destroyed data.** `updateConnectionState` cleared the shopping list on disconnect; `resetHomeSessionIfNeeded` deleted cart rows when the home screen appeared.
- **Nothing was tested.** No test target existed. `SharedLogic` was an empty package scaffold while the shared types sat in a folder compiled into both apps.

## Scope

One iPad cart, one iPhone, local network only, no cloud for core shopping. That constraint is what makes the rest decidable: with two devices and a known owner, explicit confirmation replaces account systems, and a single writer replaces distributed agreement.

## Where authority lives

| State | Authority |
|---|---|
| Cart lines, quantities, prices, revision | iPad |
| Durable shopping session | iPad SwiftData |
| Verification decisions and provenance | iPad |
| Phone view of the cart | Read-only replica of the last committed snapshot |
| Unsent phone command | Phone, on disk, until it reaches a terminal outcome |
| Pairing credential | Keychain on each device |

The phone sends commands with an expected revision. It never sends cart state.

## Six decisions worth defending

### 1. Revision plus journal, not deltas

Every command carries `expectedRevision` and a command id. The cart applies it through a pure `CartCommandProcessor`, persists the resulting lines, the session revision and a receipt in **one** save, then publishes a snapshot.

Why: retries are unavoidable across a dropped link, and the alternative is reconciling two divergent states. A retry with a known id returns the original receipt. A retry with a stale revision is rejected with the current revision.

Cost, stated in the source: the receipt journal is bounded at 256 entries. After eviction, a retry that keeps its original revision is rejected as stale, but a caller who rebuilds the same id against the *current* revision will apply it again. That is a documented boundary, not an accident.

### 2. A human confirms a pairing, and the credential outlives the QR

The QR carries a 90 second single-use invitation with a 32 byte secret. The cart speaks first with a challenge and its own salt; the phone answers with an HMAC binding both salts, the session, and its identity; the cart confirms on screen, persists a Keychain credential, then acks with a proof of its own.

Why the cart speaks first: a proof sent in the first message cannot bind a salt the cart has not sent yet. Round 1 of review caught that my original handshake was circular, and the fix was protocol order, not code.

Why a credential: a single-use invitation and "reconnect without rescanning" are contradictory. The invitation binds a device once; the credential reconnects with fresh challenges and fresh salts. Unpair deletes it.

### 3. Authenticated encryption, not TLS

The stream is HKDF-SHA256 per direction from the invitation secret, then ChaChaPoly with an 8 byte counter header, per-connection salts, and replay rejection.

Why not TLS: Network framework does not expose PSK, and the alternatives were a bundled private key (which authenticates nothing) or on-device X.509 generation (untestable here). The source says in plain words that this is authenticated encryption of the application stream and not a substitute for TLS. That sentence is the trade, written down where the next person will find it.

### 4. Mismatch is not failure, it is review

Camera detections are observations with confidence and model version. An attempt opened by a scan resolves to `machineSupported` only when enough recent observations agree on the expected label above a threshold. A mismatch or a timeout resolves to a state that **requires a human decision**, keeps the attempt open, refuses further machine evidence, and offers confirm or cancel.

Why: the prototype treated any new label as an insertion. That silently adds the wrong item and reports theft for a shadow. It also had no correction path at all.

Two consequences that matter for measurement. Manual confirmation is allowed with zero observations, because a camera that sees nothing must not stop a shopper, and that case is recorded as `confirmedWithoutEvidence`. A confirmation after a mismatch keeps the mismatch labels as `priorAssessment`. Without those two facts the project cannot answer "how often did the camera actually help", which is the only interesting question about it.

### 5. The projection, declared

`GroceryItem` remains the model every existing view reads, but it is now a **derived projection** written by exactly one place: the command service, after a successful save. Views were not migrated to the new store.

Why: a full UI migration was a larger change than the problem justified, and the single-writer rule is what makes the projection honest. Cost: the rule is enforced by convention and review, not by the type system.

### 6. Money is computed once, in the package

`CartPricing` turns catalog prices plus `PricingRule` values into per-line subtotal, discount and total, then cart totals. Rules describe intent (`buyQuantityPercentOff`, `buyQuantityFixedOff`) rather than product names, the shopper gets the best matching rule, rounding is integer half-up to the nearest rupiah computed per line and summed, and every total is derived rather than accepted. The cart puts `CartPricing` in the snapshot, and the review panel, the cart list and payment read that one answer.

Why: the same cart was previously priced in three places, one of them keyed by product name inside a view and rounded to the nearest thousand. Money is state, and state has one authority on this cart.

What this cost, stated plainly. Real carts now display nearest-rupiah amounts rather than the old nearest-thousand rounding, which is a visible change. The "Buy N more, get X% off" hint did not survive the move intact: it came back as module output, `promoHints` telling the cart how many more units trigger a rule and what that saves in money, so the view renders a sentence and computes nothing. And building the module produced the most repeated defect of the project: every value that stopped being stored also lost its validation until review put it back at the constructor (`Cart` totals, `CartPricing` totals, `PricedLine.total`). Deriving a value is only safe if the invariant moves with it.

## What the review loop actually caught

Each slice went through 2 to 5 rounds of an independent reviewer before approval. Every round found something, and the findings were almost never "this function is wrong". They were lifecycle and ordering. A representative sample, because this is the most transferable part of the work:

| Class | Defect | Why tests missed it |
|---|---|---|
| ARC lifetime | A `PeerSession` was only retained once its connection became ready, so weak captures went nil and the cart never sent its challenge | Unit tests never crossed the Network callback boundary |
| Initialization order | The code that derived stream keys ran after the live invitation was cleared, so the first pairing established with no streams | Both paths were individually correct |
| Event identity | `lastOutcome` was equatable, so two identical additions produced equal values, `onChange` never fired, and the screen stayed in a validating state with the scanner disabled | The value was correct, the event was missing |
| Publish before persist | A snapshot could be published for a cart whose save had not landed | Nothing in process failed |
| Framing mode | The phone decoded a whole TCP read as plaintext, so an ack coalesced with the first sealed snapshot dropped the connection | Tests fed one message at a time |
| Invalid states representable | `Cart` and `CartLine` were publicly constructible and their synthesized decoding bypassed validation, so a decoded cart could carry duplicates or a zero quantity into `apply` | Tests only built valid carts |
| Identity outliving context | A retained phone command remembered an id and a revision but not which cart and session it belonged to, so a retry after re-pairing could apply to a different cart | Single-cart tests |
| Recovery with no exit | A failed delete left an obligation that could not be retried in a later session nor cleared, so eight of them would lock the phone out of sending | Not exercised at all |
| False durability claim | The code claimed a synced write while using atomic rename, which survives a process kill but not a power loss at the rename | Comments are not tests |

Two patterns are worth naming. First, **the domain core was stable early**; nearly all defects lived in wiring between correct components. Second, **the phone's persistence layer has no automated tests at all**, which is exactly where the last three rounds of findings landed.

## Automated evidence

- 118 Swift Testing cases in `SharedLogic`, including 1,070 parameterized split positions for the handshake.
- Fault injection against unmodified production code: byte-splitting, seeded random chunking, duplication, reordering, drops, corruption, truncation, replayed invitations, duplicate commands, lost replies, stale revisions, and 50 commands in one session with invariants checked.
- Both app targets build without warnings on iOS 27 simulators.

What these prove: the protocol, the crypto framing, the handshake state machine and the cart domain behave as documented under hostile delivery in process.

What they do not prove: anything about Network framework, Keychain, SwiftData migration, AVFoundation, or wall clock behaviour on a device.

## Recovery behaviour as built

| Event | Behaviour |
|---|---|
| Transport drops mid-shopping | Cart keeps state, phone marks its replica stale, no cart mutation happens |
| Phone command reply lost | Command id retained on disk; same-id retry returns applied or duplicate; fresh ids refused until resolved |
| Phone killed with a command outstanding | Record restored on launch as unresolved; same-id retry settles it |
| Cart killed | Session, lines and receipts reload; phone re-authenticates and receives the authoritative snapshot |
| QR expires or is revoked | Pending QR peers get an error and are closed; established and credential peers are untouched |
| Camera sees the wrong item | Attempt goes to review, cart untouched, confirm or cancel required |
| Provenance write fails | Cart still works, warning shown, outcome queued and retried; nothing claims it was saved |
| Storage unreadable at launch | Commands refused with an actionable message; re-read attempted before sending |

## Deliberately not implemented

- **Phone commands have no UI.** The channel is implemented and tested; no screen sends one yet.
- **Real recommendations.** What ships is demo output: `AprioriEngine` trained on ten hand-written baskets and fed from the live cart lines, labelled "Sample recommendations, demo data" in the interface. No model, no personalisation, nothing persisted, and it never appears in a snapshot.
- **Payment, cashier assignment, login, receipts.** Mock or sample data, unchanged, and not wired to the new cart authority.
- **Promotion rules.** Hardcoded by product name in `CartListView`.
- **Shopping list and language sync.** Removed with the unauthenticated transport, not yet rebuilt on the command channel.
- **Multi-object tracking.** Rejected for scope with a written reason: one item at a time, and tracking would not prove insertion, quantity or SKU identity.

## Known limitations

1. **No hardware run.** The three tests that would change this: pairing over peer-to-peer Wi-Fi, reconnect after a force-quit, and a snapshot arriving after a command.
2. **No tests for phone persistence or camera lifecycle.** The largest coverage hole.
3. **Power-loss durability.** Writes use atomic rename without fsync. A kill survives, a power cut at the rename may not. Deletes are only believed once the file is gone.
4. **Bounded idempotency.** 256 receipts; after eviction a rebuilt same-id command can apply again.
5. **One session per cart, one phone per cart.** No multi-session or multi-cart model; `PersistedCartLine.productID` is unique across rows.
6. **The projection rule is social.** One writer by convention and review, not by construction.
7. **A camera label must map to a catalog product.** Unresolvable legacy rows block commands until a human resets the cart.
8. **Quarantine is not tamper-proof.** A quarantined record is ignored by filename, so renaming one to a canonical pending name would load it again. That is outside the threat model, but the filename is not validated against its payload.
9. **Existence checks conflate failure with absence.** A metadata lookup that fails after a successful rename is not distinguished from a confirmed not-found, so the narrowest filesystem fault could still allow a replacement.
10. **Evidence files are bounded best-effort.** Pruning runs at load, not at save, and removal failures are ignored, so the two-file bound can be exceeded.
11. **No formatter or linter gate.** The repo has no `.swiftformat` or lint script, and the global `swiftformat` defaults disagree with its whitespace. Style is maintained by hand and review.

## What I would do next, in order

1. **Run it on two devices** and record the three results above, pass or fail.
2. **Add a test target for the phone** and the store, with an injectable base directory. Every late finding lived there.
3. **Add a formatter and lint gate** (`.swiftformat` plus a script), so style stops being a review topic and dead code shows up automatically.
4. **Wire one phone affordance** to the command channel, most likely remove-item, so the channel has a user-facing purpose.

## Reproduce

```sh
git clone https://github.com/fadilhim/smart-cart.git
cd smart-cart
git switch feat/reference-implementation

cd SharedLogic && swift test

xcodebuild build -project CH4-IOT-CART.xcodeproj -scheme cart_device \
  -destination 'platform=iOS Simulator,id=<ipad-simulator>' -quiet
xcodebuild build -project CH4-IOT-CART.xcodeproj -scheme CH4-IOT-CART \
  -destination 'platform=iOS Simulator,id=<iphone-simulator>' -quiet
```

## Attribution

The original prototype and its concept are the work of the Academy CH4 IoT team (Adi, Eldia, Fadil, Pelangi, Rizky) as described in the upstream README. This branch is the systems work on top of it: protocol, pairing, domain core, command channel, verification core and review loop.
