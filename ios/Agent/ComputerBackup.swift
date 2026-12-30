import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Transfer only phone-authored ratings and notes, never account or notification state.
struct ComputerBackup:Codable,Equatable {
    struct Note:Codable,Equatable {
        let text:String
        let modified:Int64
    }
    private struct Packet:Codable {let version:Int,body:Data,checksum:String}
    static let limit=24*1024*1024
    var ratings=[String:Int]()
    var notes=[String:Note]()
    var count:Int {ratings.count+notes.count}
    private static func noteID(_ name:String)->Bool {
        name.utf8.count==64 && name.utf8.allSatisfy{(48...57).contains($0) || (97...102).contains($0)}
    }
    private func validate() throws {
        guard count<=100_000, ratings.allSatisfy({key,value in
            let parts=key.split(separator:":",omittingEmptySubsequences:false)
            return key.utf8.count<=160 && parts.count==2 && parts.allSatisfy{!$0.isEmpty} &&
                key.utf8.allSatisfy{(48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45,58,95].contains($0)} &&
                (1...10).contains(value)
        }),notes.allSatisfy({key,item in
            Self.noteID(key) && item.text.utf8.count<=1_048_576 && (0..<253402300800).contains(item.modified)
        }) else {throw TransferFailure.invalid}
        guard try JSONEncoder().encode(ratings).count<=2_000_000 else {throw TransferFailure.large}
    }
    func export() throws ->Data {
        try validate()
        let body=try JSONEncoder().encode(self)
        guard body.count<=Self.limit else {throw TransferFailure.large}
        let data=try JSONEncoder().encode(Packet(version:1,body:body,checksum:agentHash(body)))
        guard data.count<=Self.limit else {throw TransferFailure.large}
        return data
    }
    static func decode(_ data:Data)throws ->Self {
        guard data.count<=limit else {throw TransferFailure.large}
        let packet=try JSONDecoder().decode(Packet.self,from:data)
        guard packet.version==1,packet.checksum==agentHash(packet.body) else {throw TransferFailure.invalid}
        let value=try JSONDecoder().decode(Self.self,from:packet.body)
        try value.validate()
        return value
    }
    static func read(_ directory:URL)throws ->Self {
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true)
        guard try fm.attributesOfItem(atPath:directory.path)[.type] as? FileAttributeType == .typeDirectory else {
            throw TransferFailure.invalid
        }
        let ratings=try ComputerRatingFile(url:directory.appendingPathComponent("ratings-v1.json")).values
        var snapshot=Self(ratings:ratings)
        let names=try fm.contentsOfDirectory(atPath:directory.path)
        guard names.count<=100_001 else {throw TransferFailure.large}
        var bytes=0
        for name in names where name != "ratings-v1.json" {
            let key=String(name.dropLast(4))
            guard name.hasSuffix(".txt"),noteID(key) else {throw TransferFailure.invalid}
            let url=directory.appendingPathComponent(name)
            let meta=try fm.attributesOfItem(atPath:url.path)
            guard let date=meta[.modificationDate] as? Date else {throw TransferFailure.invalid}
            let text=try ComputerNoteFile(url:url).read()
            bytes+=text.utf8.count
            guard bytes<=limit else {throw TransferFailure.large}
            snapshot.notes[key]=Note(text:text,modified:Int64(date.timeIntervalSince1970))
        }
        try snapshot.validate()
        return snapshot
    }
    func conflicts(with other:Self)->Int {
        ratings.filter{key,value in other.ratings[key].map{$0 != value} ?? false}.count +
        notes.filter{key,item in other.notes[key].map{$0.text != item.text} ?? false}.count
    }
    // Only add missing keys. An intentionally cleared note is also a local decision.
    func merging(_ other:Self)->Self {
        Self(ratings:ratings.merging(other.ratings){old,_ in old},notes:notes.merging(other.notes){old,_ in old})
    }
    func restore(_ incoming:Self,in directory:URL)throws {
        let next=merging(incoming)
        _=try next.export()
        guard next != self else {return}
        let fm=FileManager.default
        let stage=directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        defer {try? fm.removeItem(at:stage)}
        try JSONEncoder().encode(next.ratings).write(to:stage.appendingPathComponent("ratings-v1.json"),options:[.atomic,.completeFileProtection])
        for (key,item) in next.notes {
            let url=stage.appendingPathComponent(key+".txt")
            try Data(item.text.utf8).write(to:url,options:[.atomic,.completeFileProtection])
            try fm.setAttributes([.modificationDate:Date(timeIntervalSince1970:Double(item.modified))],ofItemAtPath:url.path)
        }
        guard try Self.read(stage)==next else {throw TransferFailure.invalid}
        ComputerRatingFile.writeLock.lock()
        defer {ComputerRatingFile.writeLock.unlock()}
        guard try Self.read(directory)==self else {throw TransferFailure.stalePreview}
        #if canImport(Darwin)
        // Atomic on the same volume. The old directory stays in place if the swap fails.
        guard renamex_np(stage.path,directory.path,UInt32(RENAME_SWAP))==0 else {throw TransferFailure.conflict}
        #else
        let previous=stage.appendingPathExtension("old")
        try fm.moveItem(at:directory,to:previous)
        do {try fm.moveItem(at:stage,to:directory)}
        catch {try fm.moveItem(at:previous,to:directory);throw error}
        try? fm.removeItem(at:previous)
        #endif
    }
}

import SwiftUI
import UniformTypeIdentifiers

struct ComputerBackupPage:View {
    @EnvironmentObject private var personal:ComputerPersonal
    @State private var document=TransferFile()
    @State private var importing=false
    @State private var exporting=false
    @State private var working=false
    @State private var message=""
    private struct Preview {
        let current:ComputerBackup,incoming:ComputerBackup
        var added:Int {current.merging(incoming).count-current.count}
        var conflicts:Int {current.conflicts(with:incoming)}
    }
    @State private var preview:Preview?
    private let directory=URL.applicationSupportDirectory.appending(path:"PlayLogComputerNotes")

    private func prepare(_ url:URL?) {
        working=true; message=""; preview=nil
        let folder=directory
        Task {
            defer {working=false}
            do {
                let (before,other,bytes)=try await Task.detached(priority:.userInitiated) { () throws -> (ComputerBackup,ComputerBackup?,Data?) in
                    let before=try ComputerBackup.read(folder)
                    guard let url else {return (before,nil,try before.export())}
                    let access=url.startAccessingSecurityScopedResource()
                    defer {if access {url.stopAccessingSecurityScopedResource()}}
                    let file=try TransferDisk.read(url,limit:ComputerBackup.limit)
                    return (before,try ComputerBackup.decode(file),nil)
                }.value
                if let other {preview=Preview(current:before,incoming:other)}
                if let bytes {document=TransferFile(bytes);exporting=true}
            } catch {message=error.localizedDescription}
        }
    }
    private func apply(_ result:Preview) {
        let folder=directory
        working=true
        Task {
            defer {working=false;preview=nil}
            do {
                try await Task.detached(priority:.userInitiated) {
                    try result.current.restore(result.incoming,in:folder)
                }.value
                await personal.loadRatings()
                message="已恢复 \(result.added) 条，保留本机冲突 \(result.conflicts) 条"
            } catch {message=error.localizedDescription}
        }
    }
    var body:some View {
        Form {
            Section {
                Button("导出评分与手记"){prepare(nil)}
                Button("从文件恢复"){importing=true}
            } footer:{Text("备份含明文手记，请妥善保存。提醒仅在原设备生效。")}
            if let preview {
                Section("恢复预览") {
                    LabeledContent("备份中的评分",value:String(preview.incoming.ratings.count))
                    LabeledContent("备份中的手记",value:String(preview.incoming.notes.count))
                    LabeledContent("新增",value:String(preview.added))
                    LabeledContent("冲突 · 保留本机",value:String(preview.conflicts))
                    LabeledContent("相同 · 跳过",value:String(preview.incoming.count-preview.added-preview.conflicts))
                    Button("仅恢复新增记录"){apply(preview)}.disabled(preview.added==0)
                    Button("取消",role:.cancel){self.preview=nil}
                }
            }
            if working {ProgressView()}
            if !message.isEmpty {Text(message).font(.footnote)}
        }.disabled(working).modifier(PlayLogListChrome()).modifier(PlayLogPageChrome(title:"评分与手记"))
        .fileExporter(isPresented:$exporting,document:document,contentType:.json,defaultFilename:"OneLog-Computer-Notes") {result in
            switch result {
            case .success:message="备份已导出"
            case .failure(let error):message=error.localizedDescription
            }
        }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.json]) {result in
            do {prepare(try result.get())} catch {message=error.localizedDescription}
        }
    }
}
