//
//  ModrinthModpackInstaller.swift
//  PCL.Mac
//
//  Downloads, extracts and installs Modrinth modpacks with their Minecraft
//  and mod-loader dependencies.
//

import Foundation
import SwiftyJSON
import ZIPFoundation

public class ModrinthModpackInstaller {
    /// Creates a new install task group. The task group owns the installation
    /// flow and must be started from its `"modpack"` task.
    public static func createTasks(version: ProjectVersion, minecraftDirectory: MinecraftDirectory) -> InstallTasks {
        let tasks = InstallTasks([:])
        let task = ModrinthModpackInstallTask(version: version, minecraftDirectory: minecraftDirectory)
        task.installTasks = tasks
        tasks.addTask(key: "modpack", task: task)
        DataManager.shared.inprogressInstallTasks = tasks
        return tasks
    }
}

private final class ModrinthModpackInstallTask: InstallTask {
    private let version: ProjectVersion
    private let minecraftDirectory: MinecraftDirectory
    fileprivate weak var installTasks: InstallTasks?

    @Published private var state: InstallState = .waiting
    private let fileManager = FileManager.default

    fileprivate init(version: ProjectVersion, minecraftDirectory: MinecraftDirectory) {
        self.version = version
        self.minecraftDirectory = minecraftDirectory
    }

    public override func getTitle() -> String {
        "Modrinth 整合包安装：\(version.name)"
    }

    public override func start() {
        Task {
            await run()
        }
    }

    @MainActor
    private func run() async {
        state = .inprogress
        let workURL = SharedConstants.shared.temperatureURL.appendingPathComponent("Modpack-\(UUID().uuidString)")
        var createdInstanceURL: URL?
        var didFinish = false

        do {
            try fileManager.createDirectory(at: workURL, withIntermediateDirectories: true)
            updateStage(.modpackDownload)
            totalFiles = 1
            remainingFiles = 1

            let archiveURL = workURL.appendingPathComponent("modpack.mrpack")
            log("正在下载整合包: \(version.name) (\(version.downloadURL.absoluteString))")
            try await SingleFileDownloader.download(
                url: version.downloadURL,
                destination: archiveURL,
                replaceMethod: .replace
            ) { [weak self] progress in
                self?.currentStagePercentage = progress
            }

            updateStage(.modpackExtract)
            let unpackedURL = workURL.appendingPathComponent("unpacked", isDirectory: true)
            try fileManager.createDirectory(at: unpackedURL, withIntermediateDirectories: true)
            try fileManager.unzipItem(at: archiveURL, to: unpackedURL)

            let indexURL = unpackedURL.appendingPathComponent("modrinth.index.json")
            guard fileManager.fileExists(atPath: indexURL.path) else {
                throw MyLocalizedError(reason: "整合包中缺少 modrinth.index.json。")
            }
            let index = try ModrinthModpackIndex(json: try JSON(data: Data(contentsOf: indexURL)))
            log("已解析整合包 \(index.name)，需要 Minecraft \(index.dependencies.minecraft)，文件数 \(index.files.count)")
            guard !index.dependencies.requiresQuilt else {
                throw MyLocalizedError(reason: "不受支持的加载器: Quilt")
            }
            let loaderNames = [
                index.dependencies.requiresFabric,
                index.dependencies.requiresForge,
                index.dependencies.requiresNeoforge
            ].filter { $0 }.count
            guard loaderNames <= 1 else {
                throw MyLocalizedError(reason: "整合包声明了多个 Mod 加载器，暂不支持。")
            }

            let instanceURL = minecraftDirectory.versionsURL.appendingPathComponent(index.name)
            guard !fileManager.fileExists(atPath: instanceURL.path) else {
                throw MyLocalizedError(reason: "已存在与整合包同名的实例：\(index.name)")
            }
            try fileManager.createDirectory(at: instanceURL, withIntermediateDirectories: true)
            createdInstanceURL = instanceURL

            guard let tasks = installTasks else {
                throw MyLocalizedError(reason: "安装任务已失效，请重试。")
            }
            guard let minecraftTask = MinecraftInstaller.createTask(
                index.dependencies.minecraftVersion,
                index.name,
                minecraftDirectory
            ) as? MinecraftInstallTask else {
                throw MyLocalizedError(reason: "无法创建 Minecraft 安装任务。")
            }
            tasks.addTask(key: "minecraft", task: minecraftTask)

            if let fabricVersion = index.dependencies.fabricLoader {
                tasks.addTask(key: "fabric", task: FabricInstallTask(loaderVersion: fabricVersion))
            } else if let forgeVersion = index.dependencies.forge {
                tasks.addTask(key: "forge", task: ForgeInstallTask(forgeVersion: forgeVersion))
            } else if let neoforgeVersion = index.dependencies.neoforge {
                tasks.addTask(key: "neoforge", task: NeoforgeInstallTask(neoforgeVersion: neoforgeVersion))
            }

            try await minecraftTask.startTask(minecraftTask)
            minecraftTask.currentState = .finished

            updateStage(.modpackFiles)
            totalFiles = index.files.count + 1
            remainingFiles = index.files.count
            let destinations = index.files.map { instanceURL.appendingPathComponent($0.path) }
            if !index.files.isEmpty {
                log("正在下载整合包文件，共 \(index.files.count) 个")
                try await MultiFileDownloader(
                    task: self,
                    urls: index.files.map(\.downloadURL),
                    destinations: destinations
                ).start()

                for (file, destination) in zip(index.files, destinations) {
                    guard let expectedSHA1 = file.hashes["sha1"], !expectedSHA1.isEmpty else { continue }
                    let actualSHA1 = try Util.sha1OfFile(url: destination)
                    guard actualSHA1.caseInsensitiveCompare(expectedSHA1) == .orderedSame else {
                        throw MyLocalizedError(reason: "整合包文件校验失败：\(file.path)")
                    }
                }
            }

            updateStage(.modpackOverrides)
            try copyOverrides(from: unpackedURL.appendingPathComponent("overrides"), to: instanceURL)
            try copyOverrides(from: unpackedURL.appendingPathComponent("client-overrides"), to: instanceURL)

            state = .finished
            didFinish = true
            log("整合包 \(index.name) 安装完成")
            minecraftDirectory.loadInnerInstances()
            hint("整合包 \(index.name) 安装完成！", .finish)
            complete()
        } catch {
            if error is CancellationError {
                state = .failed
                log("整合包安装已取消")
                DataManager.shared.inprogressInstallTasks = nil
            } else {
                err("无法安装整合包: \(error.localizedDescription)")
                state = .failed
                PopupManager.shared.show(.init(
                    .error,
                    "无法安装整合包",
                    "\(error.localizedDescription)\n若要反馈此问题，你可以进入设置 > 其它 > 打开日志，将选中的文件发给别人。",
                    [.ok]
                ))
                DataManager.shared.inprogressInstallTasks = nil
            }
        }

        if !didFinish, let createdInstanceURL {
            try? fileManager.removeItem(at: createdInstanceURL)
            MinecraftInstance.clearCache(for: createdInstanceURL)
        }
        try? fileManager.removeItem(at: workURL)
    }

    private func copyOverrides(from root: URL, to destination: URL) throws {
        guard fileManager.fileExists(atPath: root.path) else { return }
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else {
            throw MyLocalizedError(reason: "无法读取整合包覆盖文件。")
        }
        let rootComponents = root.standardizedFileURL.pathComponents
        for case let source as URL in enumerator {
            let components = source.standardizedFileURL.pathComponents
            guard components.count > rootComponents.count else { continue }
            let relative = components.dropFirst(rootComponents.count).joined(separator: "/")
            let target = destination.appendingPathComponent(relative)

            let isDirectory = try source.resourceValues(forKeys: [.isDirectoryKey]).isDirectory ?? false
            if isDirectory {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fileManager.fileExists(atPath: target.path) {
                    try fileManager.removeItem(at: target)
                }
                try fileManager.copyItem(at: source, to: target)
            }
        }
    }

    public override func getInstallStates() -> [InstallStage: InstallState] {
        let allStages: [InstallStage] = [.modpackDownload, .modpackExtract, .modpackFiles, .modpackOverrides]
        var result: [InstallStage: InstallState] = [:]
        if let currentIndex = allStages.firstIndex(of: stage) {
            for (index, item) in allStages.enumerated() {
                if index < currentIndex {
                    result[item] = .finished
                } else if index == currentIndex {
                    result[item] = state
                } else {
                    result[item] = .waiting
                }
            }
        } else {
            for item in allStages {
                result[item] = stage == .end ? .finished : .waiting
            }
        }
        return result
    }
}
