import { Router, type Request, type Response } from "express";
import { supabase } from "../supabase";
import { apiError } from "../lib/errors";
import { isUuid } from "../facts/validate";
import { mapTrackIntroError, parseIntroBody, type DbError } from "../lib/trackIntros";

// Track intros — the CMS side (api-contract.md §16, migrations 148 + 149).
// Mounted at /tracks behind jwtAuthMiddleware, so every caller is an admin. Parents never come
// here: the app calls my_track_intros() and mark_track_intro_seen() on Supabase directly.

type Result<T> = { data: T | null; error: DbError | null };

// The database surface, injectable so the tests can drive these same routes against a fake or
// against a local Postgres.
export type TrackIntroDb = {
  trackExists(trackId: string): Promise<Result<boolean>>;
  getIntro(trackId: string): Promise<Result<unknown>>;
  rpc(fn: "save_track_intro" | "approve_track_intro", args: Record<string, string | null>): Promise<Result<unknown>>;
};

// track_intros and its functions are not in database.types.ts until 148 is applied on Moosii.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
const db = supabase as any;

const liveDb: TrackIntroDb = {
  async trackExists(trackId) {
    const { data, error } = await db.from("tracks").select("id").eq("id", trackId).maybeSingle();
    return { data: !!data, error };
  },
  getIntro: (trackId) => db.from("track_intros").select("*").eq("track_id", trackId).maybeSingle(),
  rpc: (fn, args) => db.rpc(fn, args),
};

function sendDbError(res: Response, what: string, error: DbError): void {
  const mapped = mapTrackIntroError(error);
  if (mapped) { apiError(res, mapped.status, mapped.code, mapped.message); return; }
  console.error(`[track-intro] ${what} failed: ${error.message}`);
  apiError(res, 500, "db_error", error.message ?? "Database error");
}

export function createTrackIntrosRouter(store: TrackIntroDb = liveDb): Router {
  const router = Router();

  // A malformed id can name no track.
  const trackId = (req: Request, res: Response): string | null => {
    if (isUuid(req.params.id)) return req.params.id;
    apiError(res, 404, "track_not_found", "No such track.");
    return null;
  };

  // GET /tracks/:id/intro — the intro in whatever state it is in, or null if none is written.
  router.get("/:id/intro", async (req: Request, res: Response): Promise<void> => {
    const id = trackId(req, res);
    if (!id) return;
    const intro = await store.getIntro(id);
    if (intro.error) { sendDbError(res, "read", intro.error); return; }
    if (!intro.data) {
      const track = await store.trackExists(id);
      if (track.error) { sendDbError(res, "track lookup", track.error); return; }
      if (!track.data) { apiError(res, 404, "track_not_found", "No such track."); return; }
    }
    res.json({ intro: intro.data ?? null });
  });

  // PUT /tracks/:id/intro — create or replace the text. ALWAYS returns it to draft; if it was
  // approved, save_track_intro writes the 'unapprove' audit row in the same transaction.
  router.put("/:id/intro", async (req: Request, res: Response): Promise<void> => {
    const id = trackId(req, res);
    if (!id) return;
    const parsed = parseIntroBody(req.body);
    if (!parsed.ok) { apiError(res, 400, "invalid_intro", parsed.message); return; }
    const { data, error } = await store.rpc("save_track_intro", {
      p_track_id: id,
      p_title: parsed.value.title,
      p_body: parsed.value.body,
      // The verified JWT user, never the body (invariant 7). The function refuses a null actor.
      p_actor_id: req.user?.id ?? null,
      p_actor_role: req.user?.role ?? null,
    });
    if (error) { sendDbError(res, "save", error); return; }
    res.json({ intro: data });
  });

  // POST /tracks/:id/intro/approve — after this, parents with the track can see it.
  //
  // GATE, v1: any admin (the mount's jwtAuthMiddleware), which is LOOSER than every other approve
  // route. BEFORE REAL USERS this becomes can_approve_clinical:
  //   if (!hasCapability(req.user, "clinical")) { apiError(res, 403, "forbidden", …); return; }
  router.post("/:id/intro/approve", async (req: Request, res: Response): Promise<void> => {
    const id = trackId(req, res);
    if (!id) return;
    const { data, error } = await store.rpc("approve_track_intro", {
      p_track_id: id,
      p_actor_id: req.user?.id ?? null,
      p_actor_role: req.user?.role ?? null,
    });
    if (error) { sendDbError(res, "approve", error); return; }
    res.json({ intro: data });
  });

  return router;
}

export default createTrackIntrosRouter();
