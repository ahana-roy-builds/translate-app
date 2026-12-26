#!/usr/bin/env python3
"""Capture release UI evidence on iOS simulators and assemble an offline review package."""
import argparse
import hashlib
import html
import json
import re
import struct
import subprocess
import tempfile
import zipfile
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
UI = "LocalLingoUITests/OnboardingJourneyTests/"
FIXTURE = "LocalLingoTests/ContinuousTranscriptPresentationTests/testWaveRibbonExchangeAtPhoneSize"
SUITES = {
    "journeys": [FIXTURE] + [UI + name for name in (
        "testDownloadAndReleaseHindiFromDetails", "testManualOnlyPairOpensManualConversation",
        "testPairModeOpensFromMainToolbarAndCanBeDismissed", "testJoinStaysVisibleWhenPickerDismissesAndSupportsRetry",
        "testPairedScreenshotShowsBothTextsAndDisconnects",
        "testMissingLanguagesKeepTalkVisibleUntilSetupIsRequested",
        "testOpenSavedConversationInEachLayoutAndEndWithOriginalDefaults",
        "testShareAppShowsQRCodeAndShareLinkFromConversationMenu",
        "testSubscriberCanChooseLanguagesAndVisitAccount", "testSubscriberCanSwitchConversationLayouts",
        "testTourMicStartsFocusedConversationAndEndRestoresBothLayouts", "testWelcomeAtLargestAccessibilityTextSize",
        "testUsageSharingIsOptionalAndCanBeChangedInSettings",
    )],
    "store": [UI + "testReleaseSubscriptionScreens"],
}
# Each label is an XCTest attachment. A missing state makes packaging fail.
SECTIONS = {
    "Onboarding": ["Welcome", "First language", "Partner language", "Preparing languages", "Usage sharing in onboarding", "Analytics privacy details"],
    "Tour": ["Tour languages", "Tour of conversation modes", "Tour microphone"],
    "Conversation": ["Wave ribbon ready", "Speak Duet Talk", "Focused Face to Face", "Paused Face to Face",
                     "Paused Face to Face with clear prompt", "Face to Face landscape", "Focused Side by Side",
                     "Paused Side by Side", "Manual conversation"],
    "Connect Phones": ["Connect Phones setup", "Connecting after selecting a partner",
                  "Paired Side by Side transcript", "Connect Phones connected controls",
                  "Return after disconnect"],
    "Translation states": ["First words", "Waiting for translation", "First translation", "Spoken translation playback",
                           "Partner replies", "Relay conversation history", "Long reply at accessibility size"],
    "History": ["History before saving a conversation", "Saved conversations", "Resumed Face to Face", "Resumed Side by Side"],
    "Subscription": ["Annual subscription", "Monthly subscription", "Subscription renewal disclosure", "Subscription account controls"],
    "Language packs": ["Download French in Face to Face", "Language packs", "Hindi pack details"],
    "Settings and sharing": ["Default language in Settings", "Usage sharing in Settings", "Relay dark settings", "Relay dark language picker",
                             "Guest account", "Share QR code"],
    "Accessibility": ["Welcome accessibility XXXL", "Language selection accessibility XXXL"],
}
REFERENCE_SECTION = "Apple subscription management"
REFERENCES = ("Available Plans", "Edit Subscription")
DEST = "platform=iOS Simulator,name=iPhone 17,OS=latest"


def output(*command):
    return subprocess.check_output(command, cwd=ROOT, text=True).strip()


def provenance():
    diff = subprocess.check_output(["git", "diff", "HEAD", "--", "ios"], cwd=ROOT)
    added = subprocess.check_output(["git", "ls-files", "--others", "--exclude-standard", "-z", "--", "ios"], cwd=ROOT)
    untracked = {name: hashlib.sha256((ROOT / name).read_bytes()).hexdigest()
                 for name in added.decode().split("\0") if name}
    return {"commit": output("git", "rev-parse", "HEAD"), "branch": output("git", "branch", "--show-current"),
            "iosWorkingTreeChanged": bool(output("git", "status", "--porcelain", "--", "ios")),
            "iosTrackedDiffSHA256": hashlib.sha256(diff).hexdigest(),
            "iosUntrackedFileSHA256": untracked,
            "configuration": "Debug", "xcode": output("xcodebuild", "-version"),
            "recordedAtUTC": datetime.now(timezone.utc).isoformat()}


def matching_store_destination():
    sdk = output("xcrun", "--sdk", "iphonesimulator", "--show-sdk-version")
    runtimes = json.loads(output("xcrun", "simctl", "list", "devices", "available", "--json"))["devices"]
    devices = runtimes.get("com.apple.CoreSimulator.SimRuntime.iOS-" + sdk.replace(".", "-"), [])
    for device in devices:
        if device["name"].startswith("iPhone"):
            return "platform=iOS Simulator,id=" + device["udid"]
    raise ValueError(f"Specify --store-destination or install an iPhone simulator for iOS {sdk}.")


def capture(run, args):
    (run / "source.json").write_text(json.dumps(provenance(), indent=2))
    subprocess.run(["xcodegen", "generate"], cwd=ROOT / "ios", check=True)
    for suite, tests in SUITES.items():
        dest = (args.store_destination or matching_store_destination()) if suite == "store" else args.destination
        if not dest.startswith("platform=iOS Simulator,"):
            raise ValueError("Release captures require an iOS Simulator destination.")
        command = ["xcodebuild", "-jobs", "3", "-project", "ios/LocalLingo.xcodeproj", "-scheme", "Speak Duet",
                   "-configuration", "Debug", "-destination", dest, "-parallel-testing-enabled", "NO",
                   "-collect-test-diagnostics", "never", "-onlyUsePackageVersionsFromResolvedFile",
                   "-resultBundlePath", str(run / (suite + ".xcresult"))]
        if args.derived_data:
            command += ["-derivedDataPath", str(args.derived_data.resolve())]
        print(f"Capturing {suite} on {dest}. Log: {run / (suite + '.log')}", flush=True)
        with (run / (suite + ".log")).open("w") as log:
            subprocess.run(command + ["-only-testing:" + t for t in tests] + ["test"], cwd=ROOT,
                           stdout=log, stderr=subprocess.STDOUT, check=True)


def get_attachments(bundle, directory, tests):
    summary = json.loads(output("xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(bundle)))
    if summary["result"] != "Passed" or summary["passedTests"] != len(tests) or summary["skippedTests"]:
        raise ValueError(f"{bundle.name} requires {len(tests)} passing tests. Inspect the test log.")
    subprocess.run(["xcrun", "xcresulttool", "export", "attachments", "--path", str(bundle),
                    "--output-path", str(directory), "--filter", "*.png"], check=True, stdout=subprocess.DEVNULL)
    shots = {}
    expected = {test.split("/", 1)[1] + "()" for test in tests}
    for record in json.loads((directory / "manifest.json").read_text()):
        if record["testIdentifier"] not in expected:
            continue
        for item in record["attachments"]:
            label = re.sub(r"_\d+_[0-9a-f-]+\.png$", "", item["suggestedHumanReadableName"], flags=re.I)
            if label in shots:
                raise ValueError(f"Duplicate capture {label}. Use a single test iteration per bundle.")
            shots[label] = (directory / item["exportedFileName"], record["testIdentifier"], item["deviceName"],
                            item["timestamp"])
    return summary, shots


def add_image(folder, entries, title, section, file, test, device, timestamp):
    data = file.read_bytes()
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError(f"{file} is not a PNG.")
    width, height = struct.unpack(">II", data[16:24])
    name = f"{len(entries) + 1:02d}-" + re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-") + ".png"
    target = folder / "screenshots" / name
    target.write_bytes(data)
    entries.append({"title": title, "section": section, "file": "screenshots/" + name, "test": test,
                    "device": device, "captureTimestamp": timestamp, "pixels": [width, height],
                    "sha256": hashlib.sha256(data).hexdigest()})


def gallery(manifest, review):
    esc = html.escape
    working_tree = " with local iOS changes" if manifest["source"]["iosWorkingTreeChanged"] else ""
    parts = ['<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">',
             '<title>Speak Duet · Release screenshots</title><style>body{font:16px/1.5 system-ui;color:#172139;background:#f5f6fa;margin:auto;padding:24px;max-width:1320px}h1,h2{line-height:1.15}nav a{display:inline-block;margin:0 1em .5em 0}section{margin:2rem 0}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(210px,100%),1fr));gap:16px}figure{margin:0;background:white;padding:12px;border-radius:14px}img{width:100%;height:340px;object-fit:contain}small{display:block}pre{white-space:pre-wrap;font:inherit}a{color:#263e99}</style>',
             '<h1>Speak Duet release screenshots</h1>',
             f'<p>{esc(manifest["source"]["branch"])} · {esc(manifest["source"]["commit"][:12])}{working_tree} · {esc(manifest["source"]["configuration"])} · {len(manifest["images"])} images</p>',
             '<h2>Visual review</h2><pre>' + esc(review) + '</pre><nav>']
    sections = list(SECTIONS) + [REFERENCE_SECTION]
    parts.extend(f'<a href="#s{i}">{esc(name)}</a>' for i, name in enumerate(sections))
    parts.append('</nav>')
    for i, name in enumerate(sections):
        parts.append(f'<section id="s{i}"><h2>{esc(name)}</h2>')
        if name == "Translation states":
            parts.append('<p>Production transcript components rendered with scripted turns. These views exercise text layout, playback indication and accessibility sizing.</p>')
        if name == REFERENCE_SECTION:
            parts.append('<p>Separately supplied device evidence. Confirm against the release candidate on a signed-in device.</p>')
            if manifest["deviceEvidenceMissing"]:
                parts.append('<p>Awaiting device captures: ' + esc(", ".join(manifest["deviceEvidenceMissing"])) + '.</p>')
        parts.append('<div class="grid">')
        for item in manifest["images"]:
            if item["section"] != name:
                continue
            title, file = esc(item["title"]), esc(item["file"])
            parts.append(f'<figure><a href="{file}"><img loading="lazy" src="{file}" alt="{title}"></a>'
                         f'<figcaption>{title}<small>{esc(item["device"])}</small></figcaption></figure>')
        parts.append('</div></section>')
    return ''.join(parts) + '</html>'


def package(run, args):
    source = json.loads((run / "source.json").read_text())
    review = args.review.read_text().strip() if args.review else "Visual inspection pending."
    if not review:
        raise ValueError("The supplied review is empty.")
    with tempfile.TemporaryDirectory(dir=run) as work:
        temp = Path(work)
        folder = temp / "review"
        (folder / "screenshots").mkdir(parents=True)
        manifest = {"source": source, "suites": {}, "images": [], "deviceEvidenceMissing": [],
                    "visualReviewSupplied": bool(args.review)}
        all_images = {}
        for suite, tests in SUITES.items():
            bundle = run / (suite + ".xcresult")
            summary, images = get_attachments(bundle, temp / suite, tests)
            manifest["suites"][suite] = {k: summary[k] for k in ("result", "passedTests", "startTime", "finishTime", "devicesAndConfigurations")}
            all_images.update(images)
        for section, labels in SECTIONS.items():
            for label in labels:
                if label not in all_images:
                    raise ValueError(f"Missing required screenshot: {label}")
                add_image(folder, manifest["images"], label, section, *all_images[label])
        for label, path in zip(REFERENCES, (args.plans, args.management)):
            if path:
                add_image(folder, manifest["images"], label, REFERENCE_SECTION, path, None, "Supplied iPhone screenshot", None)
            else:
                manifest["deviceEvidenceMissing"].append(label)
        (folder / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
        (folder / "review.txt").write_text(review + "\n")
        (folder / "index.html").write_text(gallery(manifest, review))
        archive = temp / "Speak-Duet-visual-review.zip"
        with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED) as z:
            for file in sorted(folder.rglob("*")):
                if file.is_file():
                    z.write(file, file.relative_to(folder))
        # Publish a complete, self-contained artifact only after every state was found.
        preview = run / "review"
        if preview.exists():
            if not (preview / "manifest.json").is_file():
                raise ValueError(f"Unexpected directory at {preview}")
            preview.rename(temp / "previous-review")
        folder.rename(preview)
        archive.replace(run / archive.name)
    print(run / "Speak-Duet-visual-review.zip")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--from-run", type=Path, help="Repackage an existing capture with review notes or device screenshots")
    parser.add_argument("--output", type=Path, default=ROOT / "evaluation/results/visual")
    parser.add_argument("--destination", default=DEST)
    parser.add_argument("--store-destination", help="Simulator with the matching Xcode StoreKit runtime")
    parser.add_argument("--derived-data", type=Path)
    parser.add_argument("--plans", type=Path, help="Device Available Plans PNG")
    parser.add_argument("--management", type=Path, help="Device Edit Subscription PNG")
    parser.add_argument("--review", type=Path, help="Findings written after inspecting the screenshots")
    args = parser.parse_args()
    if args.from_run:
        run = args.from_run.resolve()
    else:
        args.output.mkdir(parents=True, exist_ok=True)
        run = Path(tempfile.mkdtemp(prefix="capture-", dir=args.output)).resolve()
        print(f"Release capture: {run}", flush=True)
        capture(run, args)
    package(run, args)


if __name__ == "__main__":
    main()
