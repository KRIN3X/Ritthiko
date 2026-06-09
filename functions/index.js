/**
 * Firebase Cloud Functions:
 * - Mark rooms as "closing" with a timestamp
 * - Periodically delete closed rooms 5 minutes after host leaves
 *
 * Expected RTDB structure:
 * rooms/<roomId>/meta/closed: boolean
 * rooms/<roomId>/meta/closing_at: unix seconds (number) or null
 */

const admin = require("firebase-admin");
const { onSchedule } = require("firebase-functions/v2/scheduler");

admin.initializeApp();

const REGION = "europe-west1";
// IMPORTANT: RTDB ServerValue.timestamp is in milliseconds.
const ROOM_TTL_MS = 5 * 60 * 1000;

/**
 * Cleanup job: delete rooms 5 minutes after meta.closed becomes true.
 *
 * NOTE: Scheduled functions require Cloud Scheduler (billing may be required).
 * If deploy fails due to plan limits, we can fall back to alternative strategies.
 */
exports.cleanupClosedRooms = onSchedule(
  // Run less frequently to reduce invocations/cost. With a 5-minute TTL,
  // running every 5 minutes means rooms are typically deleted within 5–10 minutes.
  { schedule: "every 5 minutes", timeZone: "UTC", region: REGION },
  async () => {
    const db = admin.database();
    const nowMs = Date.now();
    const cutoffMs = nowMs - ROOM_TTL_MS;

    // IMPORTANT: For cost/perf, avoid scanning all rooms.
    // This query requires an index on "meta/closing_at" under "/rooms" in RTDB rules:
    // {
    //   "rules": {
    //     "rooms": { ".indexOn": ["meta/closing_at"] }
    //   }
    // }
    const roomsSnap = await db
      .ref("rooms")
      .orderByChild("meta/closing_at")
      .endAt(cutoffMs)
      .limitToFirst(500)
      .get();

    if (!roomsSnap.exists()) return;

    const updates = {};

    roomsSnap.forEach((roomSnap) => {
      const roomId = roomSnap.key;
      if (!roomId) return;

      const meta = roomSnap.child("meta").val() || {};
      if (meta.closed !== true) return;

      const closingAt = typeof meta.closing_at === "number" ? meta.closing_at : null; // ms
      if (!closingAt) return;

      if (closingAt <= cutoffMs) {
        updates[`rooms/${roomId}`] = null;
      }
    });

    if (Object.keys(updates).length === 0) return;
    await db.ref().update(updates);
  },
);
