"""PlayLog spending ledger with a disposable, account-free directory."""

import subprocess
from tempfile import TemporaryDirectory

from tests.integration.game_recovery import declaration


def main():
    source = [
        "import Foundation",
        declaration("Journal/HomeSnapshot.swift", "struct GamePurchases:"),
        """struct AccountLedger {
            let scope: String
            var directory: URL { URL(fileURLWithPath: FileManager.default.currentDirectoryPath) }
            var file: URL { directory.appendingPathComponent("accounts-"+scope+".json") }
        }""",
        declaration("Sync/Devices.swift", "private actor PurchaseFiles "),
        """
        func check() async throws {
            let storage=PurchaseFiles.shared
            let initial=try await storage.load("one")
            precondition(initial.amounts.isEmpty)
            var provenance=initial
            provenance.record("personal",amount:nil,kind:.purchased)
            provenance.record("claim",amount:nil,kind:.claimed)
            provenance.record("family",amount:nil,kind:.shared)
            precondition(provenance.valid && provenance.amounts.isEmpty && provenance.source("claim")=="免费领取")
            let migrated=try JSONDecoder().decode(GamePurchases.self,from:JSONEncoder().encode(provenance))
            precondition(migrated==provenance && migrated.source("personal")=="个人购买")
            provenance.record("family",amount:1200,kind:.shared)
            precondition(!provenance.valid)
            let paid=try await storage.save("one",original:initial,id:"copy",amount:2599)
            let other=try await storage.load("two")
            let reloaded=try await storage.load("one")
            precondition(paid==reloaded && paid.amounts["copy"]==2599 && other==initial)
            do {
                _=try await storage.save("one",original:initial,id:"copy",amount:0)
                fatalError("stale write accepted")
            } catch PurchaseFiles.Failure.changed {}
            let free=try await storage.save("one",original:paid,id:"copy",amount:0)
            precondition(free.amounts["copy"]==0)
            do {
                _=try await storage.save("one",original:free,id:"another",amount:-1)
                fatalError("negative amount accepted")
            } catch PurchaseFiles.Failure.damaged {}
            let removed=try await storage.save("one",original:free,id:"copy",amount:nil)
            precondition(removed==initial)
            let file=AccountLedger(scope:"one").directory.appendingPathComponent("paid-v1-accounts-one.json")
            let corrupt=Data("invalid".utf8)
            try corrupt.write(to:file)
            do {
                _=try await storage.save("one",original:removed,id:"copy",amount:1)
                fatalError("damaged ledger silently reset")
            } catch is DecodingError {}
            let persisted=try Data(contentsOf:file)
            precondition(persisted==corrupt)
            print("PASS: separate local ledgers, free vs unknown, stale writes rejected and damaged file preserved")
        }
        try await check()
        """,
    ]
    with TemporaryDirectory() as folder:
        subprocess.run(["swift", "-"], input="\n".join(source), text=True, cwd=folder,
                       check=True, timeout=90)


if __name__ == "__main__":
    main()
