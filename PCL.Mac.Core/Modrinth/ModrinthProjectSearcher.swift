//
//  ModrinthProjectSearcher.swift
//  PCL.Mac
//
//  Created by YiZhiMCQiu on 2025/8/12.
//

import Foundation
import SwiftyJSON

public enum ProjectType: String {
    case mod, resourcepack, shader, modpack
    
    public func getName() -> String {
        switch self {
        case .mod: "Mod"
        case .resourcepack: "资源包"
        case .shader: "光影包"
        case .modpack: "整合包"
        }
    }

    public func getURLPath() -> String {
        switch self {
        case .mod: "mod"
        case .resourcepack: "resourcepack"
        case .shader: "shader"
        case .modpack: "modpack"
        }
    }
}

public class ModrinthProjectSearcher {
    public static let shared: ModrinthProjectSearcher = .init()
    
    public var dateFormatter: ISO8601DateFormatter
    private var dependencyCache: [String: ProjectSummary?] = [:]
    
    private init() {
        self.dateFormatter = ISO8601DateFormatter()
        dateFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    }
    
    public func get(_ id: String) async throws -> ProjectSummary {
        return .init(json: try await Requests.get("https://api.modrinth.com/v2/project/\(id)", ignoredFailureStatusCodes: [404]).getJSONOrThrow())
    }
    
    private func getDependencies(_ json: JSON) async -> [ProjectDependency] {
        var dependencies: [ProjectDependency] = []
        for dependency in json["dependencies"].arrayValue {
            guard let projectId = dependency["project_id"].string else { continue }
            guard dependency["dependency_type"] != "incompatible" else { continue }
            
            let dependencySummary: ProjectSummary?
            if let cache = dependencyCache[projectId] {
                dependencySummary = cache
            } else {
                dependencySummary = try? await get(projectId)
                dependencyCache[projectId] = dependencySummary
            }
            
            if let dependencySummary = dependencySummary {
                dependencies.append(
                    .init(
                        summary: dependencySummary,
                        versionId: dependency["version_id"].string,
                        type: .init(rawValue: dependency["dependency_type"].stringValue) ?? .required
                    )
                )
            }
        }
        return dependencies
    }
    
    public func getVersion(_ version: String) async throws -> ProjectVersion {
        let json = try await Requests.get("https://api.modrinth.com/v2/version/\(version)").getJSONOrThrow()
        let summary = try await get(json["project_id"].stringValue)
        let dependencies: [ProjectDependency]
        if summary.type == .modpack {
            dependencies = []
        } else {
            dependencies = await getDependencies(json)
        }
        
        return .init(
            projectType: summary.type,
            projectId: json["project_id"].stringValue,
            name: json["name"].stringValue,
            versionNumber: json["version_number"].stringValue,
            type: json["version_type"].stringValue,
            downloads: json["downloads"].intValue,
            updateDate: dateFormatter.date(from: json["date_published"].stringValue)!,
            gameVersions: json["game_versions"].arrayValue.map { MinecraftVersion(displayName: $0.stringValue) },
            loaders: json["loaders"].arrayValue.map { ClientBrand(rawValue: $0.stringValue) ?? .vanilla },
            dependencies: dependencies,
            downloadURL: json["files"].arrayValue.first!["url"].url!
        )
    }
    
    public func getVersionMap(id: String) async throws -> ProjectVersionMap {
        let json = try await Requests.get("https://api.modrinth.com/v2/project/\(id)/version").getJSONOrThrow()
        let summary = try await get(json.arrayValue[0]["project_id"].stringValue)
        var versionMap: ProjectVersionMap = [:]
        
        for version in json.arrayValue {
            let dependencies: [ProjectDependency]
            if summary.type == .modpack {
                dependencies = []
            } else {
                dependencies = await getDependencies(version)
            }
            let version = ProjectVersion(
                projectType: summary.type,
                projectId: version["project_id"].stringValue,
                name: version["name"].stringValue,
                versionNumber: version["version_number"].stringValue,
                type: version["version_type"].stringValue,
                downloads: version["downloads"].intValue,
                updateDate: dateFormatter.date(from: version["date_published"].stringValue)!,
                gameVersions: version["game_versions"].arrayValue.map { MinecraftVersion(displayName: $0.stringValue) },
                loaders: version["loaders"].arrayValue.map { ClientBrand(rawValue: $0.stringValue) ?? .vanilla },
                dependencies: dependencies,
                downloadURL: version["files"].arrayValue.first!["url"].url!
            )
            
            var seenKeys = Set<ProjectPlatformKey>()
            for gameVersion in version.gameVersions {
                for loader in version.loaders {
                    let key = ProjectPlatformKey(loader: loader, minecraftVersion: gameVersion)
                    guard seenKeys.insert(key).inserted else { continue }
                    versionMap[key, default: []].append(version)
                }
            }
        }
        
        return versionMap
    }
    
    public func search(type: ProjectType, query: String, version: MinecraftVersion? = nil, loader: ClientBrand? = nil, limit: Int = 40) async throws -> [ProjectSummary] {
        guard ChineseSearchSupport.containsChinese(query), limit > 0 else {
            return try await searchOfficial(type: type, query: query, version: version, loader: loader, limit: limit)
        }

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else {
            return try await searchOfficial(type: type, query: query, version: version, loader: loader, limit: limit)
        }

        var results: [ProjectSummary] = []
        var seenProjectIds = Set<String>()
        var firstError: Error?
        var completedRequest = false

        func append(_ newResults: [ProjectSummary]) {
            for project in newResults where seenProjectIds.insert(project.projectId).inserted {
                results.append(project)
            }
        }

        func search(_ searchQuery: String, limit searchLimit: Int) async {
            do {
                let found = try await searchOfficial(
                    type: type,
                    query: searchQuery,
                    version: version,
                    loader: loader,
                    limit: searchLimit
                )
                completedRequest = true
                append(found)
            } catch {
                if firstError == nil { firstError = error }
            }
        }

        // Common Chinese project names are translated locally first. This is
        // far more precise than machine translation for names such as 钠 or
        // 机械动力, and it also works when the translation service is blocked.
        let aliases = await ChineseSearchSupport.aliasCandidates(for: trimmedQuery, type: type)
        for (index, alias) in aliases.enumerated() where results.count < limit {
            let aliasLimit = aliases.count == 1
                ? limit
                : min(limit, index == 0 ? max(10, limit / 2) : 8)
            await search(alias, limit: aliasLimit)
        }

        if results.count < limit, let translatedQuery = await ChineseSearchSupport.translate(trimmedQuery) {
            await search(translatedQuery, limit: min(limit, 20))
        }

        // Keep whatever the original Chinese query finds as well, especially
        // projects that already use Chinese titles or descriptions.
        if results.count < limit {
            await search(trimmedQuery, limit: limit)
        }

        guard completedRequest || !results.isEmpty else {
            throw firstError ?? NSError(domain: "ModrinthProjectSearcher", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "中文搜索失败"
            ])
        }
        return Array(results.prefix(limit))
    }

    private func searchOfficial(type: ProjectType, query: String, version: MinecraftVersion?, loader: ClientBrand?, limit: Int) async throws -> [ProjectSummary] {
        var facets = [
            ["project_type:\(type)"],
        ]
        
        if let version = version {
            facets.append(["versions:\(version.displayName)"])
        }
        if let loader = loader {
            facets.append(["categories:\(loader.rawValue)"])
        }
        
        let facetsData = try! JSONSerialization.data(withJSONObject: facets)
        let facetsString = String(data: facetsData, encoding: .utf8)!
        
        let json = try await Requests.get(
            "https://api.modrinth.com/v2/search",
            body: [
                "query": query,
                "facets": facetsString,
                "limit": limit
            ],
            encodeMethod: .urlEncoded
        ).getJSONOrThrow()
        
        return json["hits"].arrayValue.map(ProjectSummary.init(json:))
    }
}
