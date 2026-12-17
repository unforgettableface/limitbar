import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "preflight", Path(__file__).resolve().parents[1] / "scripts/check-production-pair.py"
)
preflight = importlib.util.module_from_spec(spec)
spec.loader.exec_module(preflight)


class ProductionPairTests(unittest.TestCase):
    def setUp(self):
        self.container = "iCloud.local.fixture"
        self.info = {
            "CFBundleIdentifier": "local.fixture.companion",
            "CFBundleVersion": "25",
            "LBCloudEnvironment": "Production",
            "LBCloudContainer": self.container,
        }
        self.rights = {
            preflight.ENV: "Production",
            preflight.CONTAINERS: [self.container],
            preflight.SERVICES: ["CloudKit"],
        }

    def errors(self):
        return preflight.checks(self.info, self.rights, "local.fixture.companion",
                                self.container, "25")[1]

    def test_aligned_production_pair_is_candidate(self):
        self.assertEqual(self.errors(), [])

    def test_both_container_and_environment_mismatches_are_reported(self):
        self.info["LBCloudContainer"] = "iCloud.local.old"
        self.rights[preflight.CONTAINERS] = ["iCloud.local.old"]
        self.rights[preflight.ENV] = "Development"
        self.assertEqual(len(self.errors()), 3)

    def test_missing_runtime_settings_do_not_assume_defaults(self):
        del self.info["LBCloudContainer"]
        del self.info["LBCloudEnvironment"]
        self.assertEqual(len(self.errors()), 2)

    def test_matching_version_number_not_enough_when_bundle_differs(self):
        self.info["CFBundleIdentifier"] = "local.other.companion"
        self.assertEqual(len(self.errors()), 1)
        self.assertIn("bundle:", self.errors()[0])

    def test_wrong_build_and_missing_cloud_service_fail(self):
        self.info["CFBundleVersion"] = "24"
        self.rights[preflight.SERVICES] = ["CloudDocuments"]
        self.assertEqual(len(self.errors()), 2)

    def test_container_entitlement_must_be_array(self):
        self.rights[preflight.CONTAINERS] = self.container
        self.assertEqual(len(self.errors()), 1)
