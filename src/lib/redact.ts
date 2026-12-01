// ---------------------------------------------------------------------------
// ⚠ REDACT THE BULK BEFORE IT IS STORED (2026-12-01).
//
// An image provider's raw response CONTAINS THE IMAGE, base64-encoded. Measured on Moosii:
// `image_generate` rows averaged **1,307 kB** each (max 1,637 kB) — one image batch logged
// **86 MB across 138 rows**, and 130 MB accumulated in a single hour. Two consequences, both
// real:
//
//   • STORAGE: the log grows by ~1.3 MB per generated image, for bytes that are already stored
//     properly in Supabase Storage. The log row is the only place they are useless.
//   • MEMORY: anything that reads those rows back pulls megabytes per row. The end-of-run usage
//     read-back did exactly that and OOM-killed a live image batch after its last unit — 68 of
//     70 slots done, then the process vanished and the sweep called it orphaned.
//
// So: walk the response and replace any string longer than MAX_LOGGED_STRING with a note of
// its length. Provider-agnostic on purpose — base64 hides under different keys in each API
// (`inlineData.data`, `bytesBase64Encoded`, `image.imageBytes`), and a rule keyed on field
// names would miss the next one. Everything that makes a response useful for provenance —
// model, version, finishReason, safety verdicts, token usage — is far below the threshold and
// is kept verbatim.
//
// 4 KiB: the largest legitimate TEXT response measured here is a 2.6 kB titles payload, and
// that is the whole JSON, not one string inside it.
// ---------------------------------------------------------------------------
const MAX_LOGGED_STRING = 4096;

export function redactBulkStrings(value: unknown, depth = 0): unknown {
  if (depth > 12) return value;   // runaway structure guard; real responses nest ~4 deep
  if (typeof value === "string") {
    return value.length > MAX_LOGGED_STRING
      ? `<redacted: ${value.length} chars — stored in Supabase Storage, not here>`
      : value;
  }
  if (Array.isArray(value)) return value.map((v) => redactBulkStrings(v, depth + 1));
  if (value && typeof value === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      out[k] = redactBulkStrings(v, depth + 1);
    }
    return out;
  }
  return value;
}
