from __future__ import annotations

import plistlib
import re
import struct
import unittest
from html.parser import HTMLParser
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
SITE_ROOT = ROOT / "distribution" / "locallingo-privacy"
POLICY = SITE_ROOT / "index.html"
ICON = SITE_ROOT / "assets" / "app-icon.png"
ISSUE_TEMPLATE = SITE_ROOT / ".github" / "ISSUE_TEMPLATE" / "privacy-question.yml"
CANONICAL_URL = "https://sivaramankh.github.io/locallingo-privacy/"
ISSUE_URL = (
    "https://github.com/sivaramankh/locallingo-privacy/issues/new"
    "?template=privacy-question.yml"
)


class PolicyHTMLParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.canonical_urls: list[str] = []
        self.links: list[str] = []
        self.text: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attributes = dict(attrs)
        if tag == "link" and attributes.get("rel") == "canonical":
            if href := attributes.get("href"):
                self.canonical_urls.append(href)
        if tag == "a" and (href := attributes.get("href")):
            self.links.append(href)

    def handle_data(self, data: str) -> None:
        self.text.append(data)


class PublicPrivacyPolicyTests(unittest.TestCase):
    def setUp(self) -> None:
        self.contents = POLICY.read_text(encoding="utf-8")
        self.parser = PolicyHTMLParser()
        self.parser.feed(self.contents)
        self.visible_text = re.sub(r"\s+", " ", " ".join(self.parser.text)).strip()

    def test_policy_has_stable_public_url_and_valid_links(self) -> None:
        self.assertEqual(self.parser.canonical_urls, [CANONICAL_URL])
        self.assertTrue(self.parser.links)
        self.assertTrue(all(url.startswith("https://") for url in self.parser.links))
        self.assertIn(ISSUE_URL, self.parser.links)

    def test_policy_uses_self_contained_app_icon_with_stable_dimensions(self) -> None:
        self.assertIn(
            'src="assets/app-icon.png" width="72" height="72"',
            self.contents,
        )
        header = ICON.read_bytes()[:24]
        self.assertEqual(header[:8], b"\x89PNG\r\n\x1a\n")
        self.assertEqual(struct.unpack(">II", header[16:24]), (192, 192))

    def test_policy_does_not_publish_contact_information(self) -> None:
        email_pattern = re.compile(r"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}", re.IGNORECASE)
        expected_files = {
            ".github/ISSUE_TEMPLATE/privacy-question.yml",
            ".nojekyll",
            "README.md",
            "assets/app-icon.png",
            "index.html",
        }
        actual_files = {
            path.relative_to(SITE_ROOT).as_posix()
            for path in SITE_ROOT.rglob("*")
            if path.is_file()
        }
        self.assertEqual(actual_files, expected_files)

        for path in actual_files - {"assets/app-icon.png"}:
            public_text = (SITE_ROOT / path).read_text(encoding="utf-8")
            self.assertIsNone(email_pattern.search(public_text), path)
            self.assertNotIn("mailto:", public_text.lower(), path)
        self.assertIn("Send Beta Feedback", self.visible_text)
        self.assertIn("GitHub issues are public", self.visible_text)

    def test_policy_discloses_beta_data_boundaries(self) -> None:
        for disclosure in (
            "offline-only LocalLingo Private Beta",
            "on-device speech recognition, translation, and speech playback",
            "does not send conversation audio, transcripts, translations, or saved history",
            "Raw microphone audio is not saved",
            "This setting is off by default",
            "excluded from device backups",
            "Apple also operates TestFlight",
            "share saved text using the iOS share sheet",
            "Do not post names, contact details, conversation content, screenshots, crash logs",
        ):
            self.assertIn(disclosure, self.visible_text)

    def test_policy_matches_private_beta_enforcement(self) -> None:
        config = (ROOT / "ios" / "Config" / "PrivateBeta.xcconfig").read_text(
            encoding="utf-8"
        )
        local_override = config.rfind('#include? "PrivateBeta.local.xcconfig"')
        for flag in (
            "ONLINE_FEATURES_ENABLED = NO",
            "FACE_TO_FACE_ENABLED = NO",
            "LOCAL_LLM_EXPERIMENT = 0",
        ):
            self.assertGreater(config.rfind(flag), local_override)

        manifest = plistlib.loads(
            (ROOT / "ios" / "Resources" / "PrivateBeta" / "PrivacyInfo.xcprivacy").read_bytes()
        )
        self.assertEqual(manifest["NSPrivacyCollectedDataTypes"], [])
        self.assertFalse(manifest["NSPrivacyTracking"])
        self.assertEqual(manifest["NSPrivacyTrackingDomains"], [])


class SpeakDuetPolicyTests(unittest.TestCase):
    def setUp(self) -> None:
        policy = ROOT / "distribution/speak-duet/privacy.html"
        parser = PolicyHTMLParser()
        parser.feed(policy.read_text(encoding="utf-8"))
        self.visible = " ".join(" ".join(parser.text).lower().split())
        self.links = parser.links

    def test_commerce_policy_explains_usage_sharing_and_sdk_collection(self) -> None:
        for disclosure in (
            "advanced analytics starts off", "share usage data", "basic analytics starts selected",
            "after you finish setup", "finish without sharing", "individual events", "settings",
            "deny analytics storage", "store a persistent installation id", "if you enable both options",
            "no audio", "account user id", "app-instance id", "masked ip",
            "automatically record app store purchases", "idfa", "idfv",
            "linked to google analytics 4", "standard properties offer 2 or 14 months",
            "if events are exported", "standard aggregate reports",
        ):
            with self.subTest(disclosure=disclosure):
                self.assertIn(disclosure, self.visible)
        self.assertIn("https://support.google.com/analytics/answer/10285841", self.links)
        self.assertIn("https://policies.google.com/privacy/partners", self.links)

    def test_microphone_permission_and_on_device_speech_processing(self) -> None:
        self.assertIn("asks for microphone access", self.visible)
        self.assertIn("turns your speech into text on your iphone", self.visible)
        self.assertIn("settings → privacy & security → microphone", self.visible)
        self.assertNotRegex(self.visible, r"speech[- ]recognition permissions?")

    def test_legacy_controls_and_upgrades_are_distinguished(self) -> None:
        for disclosure in (
            "share detailed analytics", "matching firebase configuration",
            "share basic usage counts", "without its service address",
            "enabled app store market", "random packet id", "no persistent installation id",
            "keeps its detailed analytics choice", "new basic analytics switch stays off",
            "discards the old counter preference and any unsent counts",
            "before finishing setup, google analytics stays off",
        ):
            with self.subTest(disclosure=disclosure):
                self.assertIn(disclosure, self.visible)

    def test_apple_translation_and_testflight_are_separate_from_optional_analytics(self) -> None:
        for disclosure in (
            "app identifier and the source and target languages",
            "exclude the original and translated text",
            "testflight automatically shares crash logs and usage information",
            "even if both speak duet analytics switches are off", "public link",
            "apple keeps beta feedback for one year", "until the relevant bugs are resolved",
        ):
            with self.subTest(disclosure=disclosure):
                self.assertIn(disclosure, self.visible)
        self.assertIn("https://developer.apple.com/documentation/translation/translationsession", self.links)
        self.assertIn("https://www.apple.com/legal/privacy/data/en/test-flight/", self.links)

    def test_account_retention_deletion_and_beta_contact(self) -> None:
        for disclosure in (
            "logged ip addresses for a few weeks", "live systems and backups within 180 days",
            "disconnects google access before deleting the firebase account",
            "earlier builds sign out of google locally", "information → app details",
            "send beta feedback", "portable copy", "withdraw consent",
        ):
            with self.subTest(disclosure=disclosure):
                self.assertIn(disclosure, self.visible)
        self.assertIn("https://firebase.google.com/support/privacy", self.links)
        self.assertIn("https://ico.org.uk/make-a-complaint/", self.links)


if __name__ == "__main__":
    unittest.main()
