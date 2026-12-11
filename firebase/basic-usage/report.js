// Uses a read-only Firestore identity, or the local demo emulators.
import { initializeApp } from "firebase-admin/app";
import { getFirestore } from "firebase-admin/firestore";
const [projectId, build, channel, daysText = "7"] = process.argv.slice(2);
const days = Number(daysText);
if (!projectId || !/^\d{1,9}$/.test(build ?? "") || !["development", "testflight", "app_store", "unknown"].includes(channel)
  || !Number.isInteger(days) || days < 1 || days > 365) {
  throw Error("Usage: npm run report -- PROJECT BUILD CHANNEL [DAYS]");
}
const db = getFirestore(initializeApp({ projectId }), "speak-duet-counts");
const today = Math.floor(Date.now() / 86400000);
const refs = Array.from({ length: days }, (_, i) => db.collection("dailyCounts").doc([today - i, build, channel].join("-")));
const totals = {};
for (const doc of await db.getAll(...refs)) {
  for (const [name, count] of Object.entries(doc.data()?.counts ?? {})) totals[name] = (totals[name] ?? 0) + count;
}
function group(prefix) {
  return Object.fromEntries(Object.entries(totals).filter(([name]) => name.startsWith(prefix))
    .map(([name, count]) => [name.slice(prefix.length), count]));
}
console.log(JSON.stringify({ build, channel, days, throughUTC: new Date().toISOString().slice(0, 10),
  firstRunMilestones: group("setup_"), screenVisits: group("visit_"), lastScreenAtBackground: group("background_"),
  conversations: Object.fromEntries(["conversation_started", "first_translation", "two_way_conversation", "history_resumed"]
    .map(key => [key, totals[key] ?? 0])) }, null, 2));
