# R07-F lifecycle contract — source-only QA

| Action | Local journal | Cloud data | Identity |
| --- | --- | --- | --- |
| Sign out | Retain all local pages and binding | No deletion | End device session |
| Disconnect this device | Retain pages and unsent history; explicit consent withdrawal | Retain existing cloud points | Account retained |
| Erase this device | Explicit authenticated key retirement and local cleanup | Retain existing cloud points | Separate sign-out |
| Delete cloud journal | Retain local journal, pause dispatch; require exact explicit disposition | Fence all old-epoch access, drain transfers, verify logical purge | Account retained |
| Delete app account | Separate choice for local copy | Complete scoped cloud purge before identity deletion | Revoke sessions, delete Firebase identity, retain only necessary retirement evidence |

No action implies deletion of external exports or copies on offline devices. The user's Google account itself is never deleted. Never claim physical provider erasure or guaranteed deletion from snapshots. A missing ACK is not success. Ordinary sign-out never creates a retirement request.

F1 fence is not purge. SQL uses the same lock as sync and backup, advances epoch, sets inactive, and retains exact intent and opaque request ID. No ordinary route may reactivate that namespace. No service route for retirement is active. Fresh verified Firebase identity and recent interactive authentication (not merely refreshed token), explicit separate approval, pending-work disposition and persistent rate limiting are prerequisites for future lifecycle gateway. Account and cloud-data intent are immutable; account deletion after a prior cloud-only retirement requires a distinct reviewed account lifecycle process. Do not silently reuse a retired namespace.

F2 required: block new object I/O, drain or reconcile in-flight requests across workers (not just a local timer), verify complete bounded storage inventory and exact absence including staged objects, then delete SQL content and release quota atomically while preserving tombstone/receipt. Storage operations via provider API only, no direct storage.objects deletion. Missing permission, timeout or uncertain listing blocks completion. Revoked old-epoch metadata requests do not by themselves prevent late physical uploads. F3 local durable intent, disconnect/erase and account deletion UX, reauthentication, exact receipt and interrupted recovery; no new public activation until all lifecycle tests pass.
