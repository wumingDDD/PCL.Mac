//
//  ModpackInstallation.swift
//  PCL.Mac
//

import Foundation

@MainActor
enum ModpackInstallation {
    static func confirmAndStart(_ version: ProjectVersion) {
        guard version.projectType == .modpack else { return }
        guard DataManager.shared.inprogressInstallTasks == nil else {
            hint("已有安装任务正在进行！", .critical)
            return
        }
        guard let directory = AppSettings.shared.currentMinecraftDirectory else {
            hint("请先选择一个 Minecraft 文件夹！", .critical)
            return
        }

        let popup = PopupModel(
            .normal,
            "安装整合包",
            "确定要下载并安装整合包「\(version.name)」吗？\n\n将自动安装它所需的 Minecraft 版本、Mod 加载器和文件。",
            [
                .init(label: "取消", style: .normal),
                .init(label: "安装", style: .accent)
            ]
        )

        Task {
            guard await PopupManager.shared.showAsync(popup) == 1 else { return }
            guard DataManager.shared.inprogressInstallTasks == nil else {
                hint("已有安装任务正在进行！", .critical)
                return
            }
            let tasks = ModrinthModpackInstaller.createTasks(
                version: version,
                minecraftDirectory: directory
            )
            DataManager.shared.router.append(.installing(tasks: tasks))
            guard let task = tasks.tasks["modpack"] else { return }
            task.start()
        }
    }
}
