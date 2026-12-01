import { test } from "node:test";
import assert from "node:assert/strict";
import { describeDbError } from "../dbError";
import { redactBulkStrings } from "../redact";

test("a normal error reads as its message plus whatever else it carried", () => {
  assert.equal(
    describeDbError({ message: "duplicate key value violates unique constraint", code: "23505" }),
    "duplicate key value violates unique constraint (code=23505)"
  );
  assert.equal(
    describeDbError({
      message: "insert or update on table violates foreign key constraint",
      code: "23503",
      details: "Key (track_id)=(abc) is not present in table tracks.",
      hint: "check the id",
    }),
    "insert or update on table violates foreign key constraint " +
      "(code=23503; details=Key (track_id)=(abc) is not present in table tracks.; hint=check the id)"
  );
});

test("a message with nothing else is returned unadorned", () => {
  assert.equal(describeDbError({ message: "permission denied for table jobs" }),
    "permission denied for table jobs");
});

// --- the two cases that both printed "undefined" ----------------------------------------

test("NULL error is reported as 'no error but no row' — not as undefined", () => {
  const s = describeDbError(null);
  assert.doesNotMatch(s, /undefined/);
  assert.match(s, /no error but returned no row/);
  // It must point at the right kind of fix: the row is missing, the write did not fail.
  assert.match(s, /nothing matched|silently filtered/);
});

test("undefined error reads the same as null", () => {
  assert.equal(describeDbError(undefined), describeDbError(null));
});

test("an error with NO message but a code names the code — the fetch-level case", () => {
  const s = describeDbError({ code: "23514", details: "Failing row contains (…)." });
  assert.doesNotMatch(s, /undefined/);
  assert.match(s, /an error with no message/);
  assert.match(s, /code=23514/);
  assert.match(s, /details=Failing row contains/);
});

test("an error with NOTHING in it points at the transport, not at the SQL", () => {
  for (const empty of [{}, { message: null }, { message: "" }, { message: "   ", code: null, details: "", hint: undefined }]) {
    const s = describeDbError(empty as never);
    assert.doesNotMatch(s, /undefined/, JSON.stringify(empty));
    assert.match(s, /no message, code, details or hint/);
    assert.match(s, /transport-level/);
    assert.match(s, /not a rejected statement/, "it must steer the reader away from their SQL");
  }
});

// --- the invariant that makes it safe to interpolate -------------------------------------

test("it never returns an empty string and never the word undefined", () => {
  const inputs: unknown[] = [
    null, undefined, {}, { message: "x" }, { code: "1" }, { message: "", code: "", details: "", hint: "" },
    { message: 42 }, { code: 7 }, { message: undefined, code: undefined },
  ];
  for (const i of inputs) {
    const s = describeDbError(i as never);
    assert.ok(s.length > 0, JSON.stringify(i));
    assert.doesNotMatch(s, /undefined/, JSON.stringify(i));
  }
});

test("non-string fields are ignored rather than stringified into the message", () => {
  // A numeric code would read as `code=7` only if we trusted it; we do not, because the shape
  // came off the wire and a number here means the object is not what we think it is.
  const s = describeDbError({ message: 42 as never, code: 7 as never });
  assert.match(s, /no message, code, details or hint/);
});

test("the real failure from 2026-12-01 now says something", () => {
  // What the image batch hit: a falsy row with a null error. Previously:
  //   "Failed to insert content_images row: undefined"
  const before = `Failed to insert content_images row: ${(null as never as { message?: string } | null)?.message}`;
  assert.equal(before, "Failed to insert content_images row: undefined", "the old behaviour, for contrast");

  const after = `Failed to insert content_images row: ${describeDbError(null)}`;
  assert.match(after, /no error but returned no row/);
  assert.doesNotMatch(after, /undefined/);
});

// --- the redaction that keeps the log (and the reader) small ----------------------------

test("redactBulkStrings replaces a base64 image payload but keeps the provenance", () => {
  // The shape an image provider actually returns: metadata worth keeping, wrapped around a
  // 1.3 MB base64 string that is already in Supabase Storage.
  const response = {
    model: "gemini-3.1-flash-image",
    finishReason: "STOP",
    usageMetadata: { promptTokenCount: 120, candidatesTokenCount: 1430, totalTokenCount: 1550 },
    candidates: [{
      content: { parts: [{ inlineData: { mimeType: "image/jpeg", data: "A".repeat(1_740_512) } }] },
      safetyRatings: [{ category: "HARM_CATEGORY_VIOLENCE", probability: "NEGLIGIBLE" }],
    }],
  };

  const out = redactBulkStrings(response) as typeof response;
  const data = out.candidates[0]!.content.parts[0]!.inlineData.data;
  assert.match(data, /^<redacted: 1740512 chars/);
  assert.ok(JSON.stringify(out).length < 2_000, `redacted payload should be tiny, was ${JSON.stringify(out).length}`);

  // Everything that makes the row useful for provenance survives verbatim.
  assert.equal(out.model, "gemini-3.1-flash-image");
  assert.equal(out.finishReason, "STOP");
  assert.deepEqual(out.usageMetadata, response.usageMetadata);
  assert.equal(out.candidates[0]!.content.parts[0]!.inlineData.mimeType, "image/jpeg");
  assert.equal(out.candidates[0]!.safetyRatings[0]!.probability, "NEGLIGIBLE");
});

test("redactBulkStrings leaves ordinary TEXT responses completely alone", () => {
  // The largest legitimate text response measured here was a 2.6 kB titles payload — whole,
  // not one string — so nothing in a text response should ever be touched.
  const titles = {
    lessons: Array.from({ length: 16 }, (_, i) => ({
      id: `L${i + 1}`,
      lesson_name: "Helping your baby lift their head",
      description: "x".repeat(300),
    })),
  };
  assert.deepEqual(redactBulkStrings(titles), titles);

  const cards = { cards: [{ text: "y".repeat(4096) }] };
  assert.deepEqual(redactBulkStrings(cards), cards, "exactly at the threshold is kept");
});

test("redactBulkStrings handles the shapes a response can arrive in", () => {
  assert.equal(redactBulkStrings(null), null);
  assert.equal(redactBulkStrings(undefined), undefined);
  assert.equal(redactBulkStrings(42), 42);
  assert.equal(redactBulkStrings(true), true);
  assert.deepEqual(redactBulkStrings([]), []);
  assert.deepEqual(redactBulkStrings(["short", "z".repeat(5000)])[1 as number], `<redacted: 5000 chars — stored in Supabase Storage, not here>`);
});

test("redactBulkStrings does not recurse for ever on a deep structure", () => {
  // 30 levels deep: the guard stops at 12 and returns the rest as-is rather than throwing.
  let deep: unknown = "leaf";
  for (let i = 0; i < 30; i++) deep = { nested: deep };
  assert.doesNotThrow(() => redactBulkStrings(deep));
});
