import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import test from "node:test";
import { getFirestore } from "firebase-admin/firestore";
import { validPacket } from "../index.js";

const now = Date.now();
const today = Math.floor(now / 86400000);
const packet = { id: randomUUID(), day: today, build: "1", channel: "development", metric: "visit_history", count: 1 };
test("only bounded counter packets with approved build and fresh day are accepted", () => {
  assert.ok(validPacket(packet, now, ["1"]));
  for (const overrides of [{ account: "unexpected" }, { metric: "unapproved_screen" }, { count: 101 }, { count: -1 },
    { count: 1.2 }, { day: today - 3 }, { day: today + 1 }, { build: "2" }, { id: "install-id" }, { channel: "other" }]) {
    assert.equal(validPacket({ ...packet, ...overrides }, now, ["1"]), false);
  }
});

test("emulated HTTP collector deduplicates parallel retries, keeps totals private, and accepts independent increments",
  { skip: !process.env.FIRESTORE_EMULATOR_HOST }, async () => {
    const project = process.env.GCLOUD_PROJECT;
    assert.ok(project?.startsWith("demo-"));
    const url = "http://127.0.0.1:5001/" + project + "/us-central1/basicUsage";
    const post = body => fetch(url, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    const db = getFirestore("speak-duet-counts");
    const total = db.collection("dailyCounts").doc([today, "1", "development"].join("-"));
    const previous = (await total.get()).data()?.counts ?? {};
    const before = previous.visit_history ?? 0;
    assert.equal((await fetch(url)).status, 405);
    assert.equal((await post({ ...packet, language_pair: "en_es" })).status, 400);
    const responses = await Promise.all([post(packet), post(packet), post({ ...packet, id: randomUUID(), count: 2 })]);
    assert.deepEqual(responses.map(r => r.status), [204, 204, 204]);
    assert.equal((await total.get()).get("counts.visit_history"), before + 3);
    assert.deepEqual(Object.keys((await db.collection("receipts").doc(packet.id).get()).data()), ["expiresAt"]);
    const path = "http://" + process.env.FIRESTORE_EMULATOR_HOST + "/v1/projects/" + project +
      "/databases/speak-duet-counts/documents/dailyCounts/" + total.id;
    assert.equal((await fetch(path)).status, 403);
    assert.equal((await fetch(path, { method: "PATCH", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ fields: { count: { integerValue: "999" } } }) })).status, 403);
    const beta = db.collection("dailyCounts").doc([today, "1", "testflight"].join("-"));
    const previousBeta = (await beta.get()).get("counts.visit_history") ?? 0;
    assert.equal((await post({ ...packet, id: randomUUID(), channel: "testflight" })).status, 204);
    assert.equal((await beta.get()).get("counts.visit_history"), previousBeta + 1);
    // One synthetic successful onboarding and face-to-face conversation for the operator report.
    const journey = ["setup_welcome", "setup_primary_language", "setup_partner_language", "setup_preparation",
      "setup_ready", "setup_tour_complete", "visit_face_to_face", "conversation_started", "first_translation",
      "setup_first_translation", "two_way_conversation", "background_face_to_face"];
    for (const metric of journey) {
      assert.equal((await post({ ...packet, id: randomUUID(), metric })).status, 204, metric);
    }
    const after = (await total.get()).data().counts;
    for (const metric of journey) assert.equal(after[metric], (previous[metric] ?? 0) + 1, metric);
    assert.equal((await total.get()).get("counts.visit_history"), before + 3);
  });
