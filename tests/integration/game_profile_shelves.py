"""Offline Swift checks for the profile spaces, including Observation macros.

Run with python3 -m tests.integration.game_profile_shelves. The Linux build
keeps account, device, profile and XCTest declarations in separate files.
This does not compile SwiftUI or use a simulator.
"""
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from tests.integration.game_accounts import model_sources
from tests.integration.game_pc_profile import foundation
from tests.integration.game_recovery import ROOT, declaration


def main():
    account = model_sources()
    # Both harnesses already supply Session, TransferDisk and TransferFailure.
    # Keep the real catalogue, device and snapshot types. Skip unrelated IO.
    device = []
    for value in foundation():
        if value.startswith("enum TransferFailure:"):
            break
        device.append(value)
    assert account[0] == device[0]
    profile = [
        "import Foundation\nimport Observation",
        declaration("App/PlayLog.swift", "func playedSeconds("),
        declaration("Journal/HomeSnapshot.swift", "struct GamePurchases:"),
        declaration("Library/Library.swift", "struct ShelfSelection:"),
        declaration("Library/Library.swift", "struct ShelfPositionMemory "),
        declaration("Design/ProfileShelf.swift", "final class ShelfAnchor "),
        declaration("Design/ProfileShelf.swift", "@Observable final class ShelfWorkspace "),
        declaration("Design/Appearance.swift", "enum ShelfPresentationPreference "),
        (ROOT / "Library/ProfileMetrics.swift").read_text(),
    ]
    tests = (ROOT.parent / "ios-tests/ProfileShelfTests.swift").read_text()
    methods = re.findall(r"    func (test\w+)\(", tests)
    assert methods and len(methods) == len(set(methods))
    runner = [
        tests.replace("@testable import PlayLog", ""),
        "XCTMain([testCase([",
        *(f'    ("{key}", ProfileShelfTests.{key}),' for key in methods),
        "])])",
    ]
    with tempfile.TemporaryDirectory() as folder:
        sources = {"Device.swift": device, "Accounts.swift": account[1:],
                   "Profile.swift": profile, "main.swift": runner}
        for name, chunks in sources.items():
            (Path(folder) / name).write_text("\n".join(chunks))
        linker = ["-use-ld=lld"] if sys.platform.startswith("linux") else []
        subprocess.run(["swiftc", "-swift-version", "5", "-j", "3", *linker, *sources,
                        "-o", "profile-tests"], check=True, timeout=180, cwd=folder)
        subprocess.run(["./profile-tests"], check=True, timeout=60, cwd=folder)


if __name__ == "__main__":
    main()
