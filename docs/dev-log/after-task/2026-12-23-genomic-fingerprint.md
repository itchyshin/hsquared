# After-task: carry the genomic input fingerprint

## Goal
The digests of the genomic matrices differ between computers, so they cannot compare fits made on two computers. The engine now also gives a digest of the inputs. The owner approved this on 2026-12-23.

## Change
R carries `construction_fingerprint` as the last provenance field. It must be 64 lowercase hexadecimal characters for a fit from markers and `NA` for a supplied `Ginv`. An engine without the field gives `NA`. The contract, `docs/design/44-v07-genomic-public-activation.md`, has a dated amendment.

## Checks
See `docs/dev-log/check-log.d/2026-12-23-genomic-fingerprint.md`.

## Tests of the tests
The tests cover the field present, absent and malformed. They failed before the change was made.

## Review
A separate AI agent reviewed both repos and agreed to merge. It recomputed the fingerprint in Python, confirmed that wrong matrices are refused and right ones accepted for up to 2,000 animals, and confirmed that no number in the saved answers changed. Its wording corrections are applied.

## Public claims
None added.

## Known limitations
The fingerprint assumes sample allele frequencies without weights, the only recipe in use.

## Next actions
None.
