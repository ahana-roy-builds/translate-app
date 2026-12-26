from __future__ import annotations

import contextlib
import importlib.util
import io
import json
import os
import plistlib
from pathlib import Path
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("commerce_validator", ROOT / "scripts" / "validate-ios-release-config.py")
validator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)


class CommerceConfigTests(unittest.TestCase):
    def validate(self, *, info_plist=ROOT / "ios/Config/Info.plist", privacy_manifest=None, **overrides):
        values = dict(
            APP_BUNDLE_IDENTIFIER="com.acme.speakduet", DEVELOPMENT_TEAM="ABCDE12345",
            APP_RUNTIME_ENVIRONMENT="commerce", RELEASE_BUILD_ID="commerce-build-0001",
            LOCAL_LLM_EXPERIMENT="0", MARKETING_VERSION="0.2.0", CURRENT_PROJECT_VERSION="2",
            SWIFT_ACTIVE_COMPILATION_CONDITIONS="COMMERCE", OTHER_SWIFT_FLAGS="",
            MICROPHONE_USAGE_DESCRIPTION="Audio is processed on-device and is not sent off this iPhone.",
            ACCOUNTS_ENABLED="YES", SUBSCRIPTIONS_ENABLED="YES", TRANSLATION_ACCESS_REQUIRED="YES",
            ONLINE_FEATURES_ENABLED="NO", FACE_TO_FACE_ENABLED="NO",
            GOOGLE_REVERSED_CLIENT_ID="com.googleusercontent.apps.123456",
            STOREKIT_MONTHLY_PRODUCT_ID="com.acme.speakduet.monthly",
            STOREKIT_ANNUAL_PRODUCT_ID="com.acme.speakduet.annual",
            PRIVACY_POLICY_URL="https://acme.dev/privacy", TERMS_URL="https://acme.dev/terms",
            SUPPORT_URL="https://acme.dev/support",
        )
        values.update(overrides)
        firebase = dict(BUNDLE_ID="com.acme.speakduet", REVERSED_CLIENT_ID="com.googleusercontent.apps.123456",
                        API_KEY="configured-api-key", GOOGLE_APP_ID="1:123456:ios:abc123",
                        PROJECT_ID="speakduet-config-test", CLIENT_ID="123456.apps.googleusercontent.com")
        original_read = validator.read_plist
        def read(path, name, errors):
            return firebase if name == "Firebase configuration" else original_read(path, name, errors)
        args = SimpleNamespace(build_environment=True, config=ROOT / "ios/Config/Commerce.xcconfig",
                               privacy_manifest=privacy_manifest, emit_resolved_config=None,
                               app_icon=ROOT / "ios/Resources/Assets.xcassets/AppIcon.appiconset/Contents.json",
                               info_plist=info_plist)
        errors = []
        with patch.dict(os.environ, values, clear=True), patch.object(validator, "read_plist", side_effect=read), contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            result = validator.validate_commerce(args, errors)
        return result, errors

    def test_both_plans_work_in_the_offline_configuration(self):
        result, errors = self.validate()
        self.assertEqual(result, 0, errors)

    def test_connect_phones_can_both_invite_and_join(self):
        # The simulator uses a fixture, so a missing radio service can otherwise go unnoticed.
        ios = ROOT / "ios"
        info = plistlib.loads((ios / "Config/Info.plist").read_bytes())
        service = "_speak-duet._tcp"
        transport = (ios / "Sources/Services/NearbyPhoneLink.swift").read_text()
        self.assertIn(f'static let service = "{service}"', transport)
        self.assertEqual(info["WiFiAwareServices"][service], {"Publishable": {}, "Subscribable": {}})
        for build in ("Debug", "Staging", "Commerce", "TestFlight", "Release"):
            with self.subTest(build=build):
                path = ios / "Config" / f"LocalLingo.{build}.entitlements"
                entitlements = plistlib.loads(path.read_bytes())
                self.assertCountEqual(entitlements["com.apple.developer.wifi-aware"], ["Publish", "Subscribe"])

    def test_analytics_collection_defaults_fail_closed(self):
        original = plistlib.loads((ROOT / "ios/Config/Info.plist").read_bytes())
        with TemporaryDirectory() as temporary:
            path = Path(temporary) / "Info.plist"
            for key in validator.ANALYTICS_DISABLED_DEFAULTS:
                for value in (None, True, "NO"):
                    with self.subTest(key=key, value=value):
                        info = original.copy()
                        if value is None:
                            info.pop(key)
                        else:
                            info[key] = value
                        path.write_bytes(plistlib.dumps(info))
                        result, errors = self.validate(info_plist=path)
                        self.assertEqual(result, 1)
                        self.assertTrue(any(key in error for error in errors), errors)

    def test_commerce_rejects_inconsistent_analytics_disclosures(self):
        original = (ROOT / "ios/Resources/Commerce/PrivacyInfo.xcprivacy").read_bytes()
        data_type = "NSPrivacyCollectedDataTypeDeviceID"
        cases = {
            "missing row": None,
            "wrong purpose": {"NSPrivacyCollectedDataTypePurposes": ["NSPrivacyCollectedDataTypePurposeAppFunctionality"]},
            "unlinked": {"NSPrivacyCollectedDataTypeLinked": False},
            "tracking": {"NSPrivacyCollectedDataTypeTracking": True},
        }
        with TemporaryDirectory() as temporary:
            path = Path(temporary) / "PrivacyInfo.xcprivacy"
            for name, changes in cases.items():
                with self.subTest(name=name):
                    manifest = plistlib.loads(original)
                    rows = manifest["NSPrivacyCollectedDataTypes"]
                    row = next(row for row in rows if row["NSPrivacyCollectedDataType"] == data_type)
                    if changes is None:
                        rows.remove(row)
                    else:
                        row.update(changes)
                    path.write_bytes(plistlib.dumps(manifest))
                    result, errors = self.validate(privacy_manifest=path)
                    self.assertEqual(result, 1)
                    self.assertTrue(any(data_type in error for error in errors), errors)

    def test_local_catalog_matches_the_two_plans_and_shared_trial(self):
        catalog = json.loads((ROOT / "ios/Config/LocalLingo.storekit").read_text())
        group, = catalog["subscriptionGroups"]
        plans = {s["productID"]: s for s in group["subscriptions"]}
        expected = {"speakduet.monthly": ("8.99", "P1M"), "speakduet.annual": ("59.99", "P1Y")}
        self.assertEqual(set(plans), set(expected))
        for product_id, (price, period) in expected.items():
            plan = plans[product_id]
            with self.subTest(product_id=product_id):
                self.assertEqual(plan["displayPrice"], price)
                self.assertEqual(plan["recurringSubscriptionPeriod"], period)
                self.assertEqual(plan["subscriptionGroupID"], group["id"])
                offer = plan["introductoryOffer"]
                self.assertEqual((offer["paymentMode"], offer["numberOfPeriods"], offer["subscriptionPeriod"]),
                                 ("free", 1, "P1W"))

    def test_online_routing_and_missing_legal_or_identity_values_block_distribution(self):
        for override in (
            dict(ONLINE_FEATURES_ENABLED="YES"), dict(TRANSLATION_ACCESS_REQUIRED="NO"),
            dict(PRIVACY_POLICY_URL="https://example.invalid/privacy"),
            dict(STOREKIT_MONTHLY_PRODUCT_ID="com.someoneelse.monthly"),
            dict(GOOGLE_REVERSED_CLIENT_ID="com.googleusercontent.apps.other"),
            dict(APP_BUNDLE_IDENTIFIER="com.other.app"),
            dict(STOREKIT_ANNUAL_PRODUCT_ID=""),
            dict(STOREKIT_ANNUAL_PRODUCT_ID="com.acme.speakduet.monthly"),
            dict(STOREKIT_ANNUAL_PRODUCT_ID="com.someoneelse.annual"),
        ):
            with self.subTest(override=override):
                result, errors = self.validate(**override)
                self.assertEqual(result, 1)
                self.assertTrue(errors)


if __name__ == "__main__":
    unittest.main()
