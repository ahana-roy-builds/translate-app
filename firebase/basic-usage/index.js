import { initializeApp } from "firebase-admin/app";
import { FieldValue, Timestamp, getFirestore } from "firebase-admin/firestore";
import { onRequest } from "firebase-functions/v2/https";
import approvedBuilds from "./approved-builds.json" with { type: "json" };

initializeApp();

const screens = ["welcome", "primary_language", "partner_language", "preparation", "tour", "face_to_face",
  "side_by_side", "manual", "history", "settings", "language_packs", "paywall", "account", "share"];
const metrics = new Set([
  ...screens.flatMap(screen => ["visit_" + screen, "background_" + screen]),
  ...["welcome", "primary_language", "partner_language", "preparation", "ready", "tour_complete", "first_translation"].map(step => "setup_" + step),
  "conversation_started", "first_translation", "two_way_conversation", "history_resumed"
]);
const dayMillis = 86400000;
const channels = new Set(["development", "testflight", "app_store", "unknown"]);

export function validPacket(value, now, allowedBuilds) {
  if (!value || typeof value !== "object" || Object.keys(value).sort().join(",") !== "build,channel,count,day,id,metric") return false;
  const today = Math.floor(now / dayMillis);
  return typeof value.id === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(value.id)
    && typeof value.build === "string" && /^\d{1,9}$/.test(value.build) && allowedBuilds.includes(value.build)
    && channels.has(value.channel) && metrics.has(value.metric)
    && Number.isSafeInteger(value.day) && value.day <= today && value.day >= today - 2
    && Number.isSafeInteger(value.count) && value.count > 0 && value.count <= 100;
}

async function addPacket(db, p) {
  // A receipt identifies just one transmission. It contains no counter, device, or session fields.
  const receipt = db.collection("receipts").doc(p.id);
  const daily = db.collection("dailyCounts").doc([p.day, p.build, p.channel].join("-"));
  await db.runTransaction(async tx => {
    if ((await tx.get(receipt)).exists) return;
    tx.create(receipt, { expiresAt: Timestamp.fromMillis((p.day + 4) * dayMillis) });
    tx.set(daily, { day: p.day, build: p.build, channel: p.channel,
      counts: { [p.metric]: FieldValue.increment(p.count) } }, { merge: true });
  });
}

export const basicUsage = onRequest({ region: "us-central1", invoker: "public", maxInstances: 2,
  memory: "256MiB", timeoutSeconds: 10, cors: false }, async (req, res) => {
  res.set("Cache-Control", "no-store");
  if (req.method !== "POST") { res.status(405).end(); return; }
  if (!req.is("application/json") || req.rawBody.length > 512 || req.originalUrl.includes("?")) {
    res.status(400).end(); return;
  }
  const allowed = process.env.FUNCTIONS_EMULATOR === "true" ? ["1"] : approvedBuilds;
  if (allowed.length === 0) { res.status(503).end(); return; }
  if (!validPacket(req.body, Date.now(), allowed)) { res.status(400).end(); return; }
  try {
    await addPacket(getFirestore("speak-duet-counts"), req.body);
    res.status(204).end();
  } catch {
    res.status(503).end();
  }
});
