"""Run the iOS local profile XCTest cases on a Swift Foundation host.

python3 -m tests.integration.game_pc_profile
No UI, device, account, remote service or personal archive is used.
"""
import re
import subprocess
import tempfile
from pathlib import Path

from tests.integration.game_recovery import ROOT, declaration


def foundation():
    models = (ROOT / "Agent/AgentVault.swift").read_text()
    index = (ROOT / "Agent/ProfileIndex.swift").read_text()
    # Vault file IO and CryptoKit are not exercised by these tests.
    return [
        (ROOT / "Session.swift").read_text(),
        declaration("Library/GameGroups.swift", "struct GroupMember:"),
        declaration("Library/GameGroups.swift", "struct GameGroup:"),
        (ROOT / "Library/GameIdentity.swift").read_text(),
        models[models.index("struct AgentRecord<"):models.index("struct AgentReceipt:")],
        "struct AgentReceipt:Decodable{}",
        models[models.index("struct AgentGame:"):models.index("struct AgentFolderItem:")],
        "func agentHash(_ data:Data)->String {data.base64EncodedString()}",
        index[:index.index("    static func read()")] + index[index.index("    static func make("):],
        (ROOT / "Agent/ComputerMetrics.swift").read_text(),
        declaration("Sync/MobileTransfer.swift", "enum TransferFailure:"),
        declaration("Sync/FolderSync.swift", "enum TransferDisk "),
        declaration("Agent/ComputerPersonal.swift", "struct ComputerRatingFile "),
        declaration("Agent/ComputerPersonal.swift", "struct ComputerNoteFile "),
        (ROOT / "Agent/ComputerHistory.swift").read_text(),
        (ROOT / "Agent/ComputerBackup.swift").read_text().split("import SwiftUI")[0],
    ]


def main():
    suite = (ROOT.parent / "ios-tests/ComputerMetricsTests.swift").read_text()
    methods = re.findall(r"    func (test\w+)\(", suite)
    assert methods
    source = foundation() + [
        suite.replace("@testable import PlayLog", ""),
        "XCTMain([testCase([",
        *(f'    ("{key}", ComputerMetricsTests.{key}),' for key in methods),
        "])])",
    ]
    with tempfile.TemporaryDirectory() as folder:
        main_file = Path(folder) / "main.swift"
        main_file.write_text("\n".join(source))
        subprocess.run(["swift", str(main_file)], check=True, timeout=120)


if __name__ == "__main__":
    main()
