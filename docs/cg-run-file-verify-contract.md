# Run-file verify contract (issue 2403)

The mode describes whether the artifact body is dispatched, not whether that
body is trustworthy or read-only. The runner is not an OS security sandbox.

- `verify`: validate regular nonempty executable artifact, supported shebang,
  syntax and lane binding; never dispatch the shell/Python payload body.
  Normal staging, lock and receipt bookkeeping may still write private
  workflow state. A successful static-only request has an exact caller
  expectation of `RESULT: CG_MULTILANE_VERIFY_STATIC_PASS` and the result
  includes `outcome=static_validation_only payload_executed=no`.
- `run`: explicitly dispatch the artifact as before, with the established
  host, route, secret, authorization and expected-result checks. A static
  marker paired with run is rejected, before dispatch.
- Legacy `verify` (including implicit/default verify) with a different or
  missing expected marker returns 72 and
  `RESULT: CG_MULTILANE_VERIFY_MIGRATION_REQUIRED`. It must not be interpreted
  as a completed live verification. Never retry by changing mode automatically.

The handoff frontend rejects inconsistent mode/marker pairs before lane selection or staging, and binds the expected marker from the exact-hash
artifact metadata; direct callers must explicitly set the same expected
marker via the existing `CGFLOW_EXPECTED_MARKER` environment contract.
A caller performing live inspection must be reviewed and migrated to a
separate explicit execution request with its existing domain result marker;
retain all route/identity/secret checks. Static-only validation does not
replace a live postboot, delivery, health, or runtime acceptance test.

Historical artifacts are not rewritten in place: their original hashes
remain evidence. Before installing this runtime on a shared device, inventory
active direct/handoff/bundle consumers, migrate or retire pending legacy
requests, check for active lanes, preserve exact prior files for rollback,
and test the candidate in an isolated state directory. A rollback to the old
driver restores the known unsafe verify behavior, so quarantine legacy
verify invocations until the corrected contract can be reinstated.

Regression coverage: actual driver shell and Python side-effect sentinels,
explicit/default legacy rejection, static expected marker, invalid syntax,
explicit run and wrong-mode rejection, exact run/log/receipt binding, foreign
lane pointer preservation, live and stale lock behavior, normalized shebangs.
