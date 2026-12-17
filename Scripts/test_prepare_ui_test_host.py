import unittest
from prepare_ui_test_host import select_device, select_device_type, select_runtime

class SimulatorSelectionTests(unittest.TestCase):
    def test_unrelated_device_specific_runtime_does_not_break_ios18_selection(self):
        device = {"udid": "old-test-device", "name": "Test Phone", "state": "Shutdown", "isAvailable": True}
        devices = {"com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4": [],
                   "com.apple.CoreSimulator.SimRuntime.iOS-18-5": [device]}
        self.assertEqual(select_device(devices, "Test Phone", (18, 5)), device)

    def test_hardware_suffix_is_not_an_os_version_component(self):
        device = {"udid": "new-test-device", "name": "Test Phone", "state": "Shutdown", "isAvailable": True}
        devices = {"com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4": [device]}
        self.assertEqual(select_device(devices, "Test Phone", (27, 2)), device)

    # Runtimes as listed on the xcode-27-arm64 runner image of 2026-12-16.
    RUNTIMES = [
        {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-0", "isAvailable": True},
        {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-1", "isAvailable": True},
        {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4", "isAvailable": True},
        {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "isAvailable": True},
    ]

    def test_created_simulator_uses_the_generic_runtime_not_a_device_specific_one(self):
        self.assertEqual(select_runtime(self.RUNTIMES, (27, 2)),
                         "com.apple.CoreSimulator.SimRuntime.iOS-27-2")

    def test_missing_runtime_is_an_error_not_a_fallback(self):
        with self.assertRaises(RuntimeError):
            select_runtime(self.RUNTIMES, (27, 3))

    def test_unavailable_runtime_is_not_used(self):
        runtimes = [{"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "isAvailable": False}]
        with self.assertRaises(RuntimeError):
            select_runtime(runtimes, (27, 2))

    def test_device_type_is_matched_by_exact_name(self):
        types = [{"name": "iPhone 17", "identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17"},
                 {"name": "iPhone 17e", "identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17e"}]
        self.assertEqual(select_device_type(types, "iPhone 17"),
                         "com.apple.CoreSimulator.SimDeviceType.iPhone-17")
        with self.assertRaises(RuntimeError):
            select_device_type(types, "iPhone 99")

if __name__ == "__main__":
    unittest.main()
