//
//  ModrinthModpackIndex.swift
//  PCL.Mac
//
//  Parsing and validation for the modrinth.index.json of a .mrpack archive.
//

import Foundation
import SwiftyJSON

public struct ModpackFile {
    public let path: String
    public let downloadURL: URL
    public let hashes: [String: String]

    public init(path: String, downloadURL: URL, hashes: [String: String] = [:]) {
        self.path = path
        self.downloadURL = downloadURL
        self.hashes = hashes
    }
}

public struct ModpackDependencies {
    public let minecraft: String
    public let fabricLoader: String?
    public let quiltLoader: String?
    public let forge: String?
    public let neoforge: String?

    public init(json: JSON) throws {
        guard let minecraft = json["minecraft"].string, !minecraft.isEmpty else {
            throw MyLocalizedError(reason: "整合包索引缺少 Minecraft 版本。")
        }
        self.minecraft = minecraft
        self.fabricLoader = json["fabric-loader"].string
        self.quiltLoader = json["quilt-loader"].string
        self.forge = json["forge"].string
        self.neoforge = json["neoforge"].string
    }

    public var requiresFabric: Bool { fabricLoader != nil }
    public var requiresQuilt: Bool { quiltLoader != nil }
    public var requiresForge: Bool { forge != nil }
    public var requiresNeoforge: Bool { neoforge != nil }
    public var minecraftVersion: MinecraftVersion { .init(displayName: minecraft) }
}

public class ModrinthModpackIndex {
    public let name: String
    public let summary: String?
    public let version: String
    public let files: [ModpackFile]
    public let dependencies: ModpackDependencies

    /// Returns whether a path from an untrusted .mrpack is a plain relative path.
    public static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else {
            return false
        }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return !components.contains { $0.isEmpty || $0 == "." || $0 == ".." }
    }

    public init(json: JSON) throws {
        let rawName = json["name"].string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawName.isEmpty, rawName != ".", rawName != "..",
              !rawName.contains("/"), !rawName.contains("\\"), !rawName.contains("\0") else {
            throw MyLocalizedError(reason: "整合包索引中的实例名称无效。")
        }

        self.name = rawName
        self.summary = json["summary"].string
        self.version = json["versionId"].stringValue
        self.dependencies = try .init(json: json["dependencies"])

        var files: [ModpackFile] = []
        var paths = Set<String>()
        for fileJSON in json["files"].arrayValue {
            if fileJSON["env"]["client"].stringValue == "unsupported" {
                continue
            }
            let path = fileJSON["path"].stringValue
            guard Self.isSafeRelativePath(path) else {
                throw MyLocalizedError(reason: "整合包包含不安全的文件路径: \(path)")
            }
            guard paths.insert(path).inserted else {
                throw MyLocalizedError(reason: "整合包包含重复的文件路径: \(path)")
            }
            guard let downloadString = fileJSON["downloads"].arrayValue.first?.string,
                  let downloadURL = URL(string: downloadString),
                  let scheme = downloadURL.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else {
                throw MyLocalizedError(reason: "整合包文件缺少有效的下载地址: \(path)")
            }
            let hashes = fileJSON["hashes"].dictionaryValue.mapValues { $0.stringValue }
            files.append(.init(path: path, downloadURL: downloadURL, hashes: hashes))
        }
        self.files = files
    }
}
