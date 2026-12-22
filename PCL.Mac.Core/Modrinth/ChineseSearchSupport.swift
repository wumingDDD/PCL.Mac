//
//  ChineseSearchSupport.swift
//  PCL.Mac
//
//  Created by PCL Community on 2026/12/22.
//

import Foundation

/// Helpers for turning common Chinese project names into Modrinth's English
/// search vocabulary. Modrinth's search endpoint has no localized index, so a
/// literal Chinese query mostly finds projects whose titles happen to contain
/// those characters.
enum ChineseSearchSupport {
    fileprivate struct Alias {
        let chinese: String
        let english: String
        let type: ProjectType
    }

    static func containsChinese(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF:
                return true
            default:
                return false
            }
        }
    }

    /// Returns English search terms for common Chinese names, exact matches
    /// first. A small curated list is always available; the larger community
    /// index is loaded on demand and cached in Application Support.
    static func aliasCandidates(for query: String, type: ProjectType) async -> [String] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else { return [] }

        let builtIn = candidates(in: builtInAliases, for: normalizedQuery, type: type)
        if !builtIn.isEmpty {
            return builtIn
        }

        return await ChineseAliasIndex.shared.candidates(for: normalizedQuery, type: type)
    }

    /// Best-effort translation used only as an additional search query. The
    /// original Chinese query is always searched as well.
    static func translate(_ query: String) async -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, containsChinese(trimmed) else { return nil }

        var components = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: "en"),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: trimmed)
        ]
        guard let url = components.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 4
        request.setValue("PCL.Mac", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let root = try JSONSerialization.jsonObject(with: data) as? [Any],
                  let sentences = root.first as? [Any] else { return nil }

            var pieces: [String] = []
            for sentence in sentences {
                if let parts = sentence as? [Any], let first = parts.first as? String {
                    pieces.append(first)
                }
            }
            let result = pieces.joined().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !result.isEmpty, normalize(result) != normalize(trimmed) else { return nil }
            return result
        } catch {
            return nil
        }
    }

    fileprivate static func candidates(in aliases: [Alias], for normalizedQuery: String, type: ProjectType) -> [String] {
        var exact: [String] = []
        var containing: [String] = []
        var containedByQuery: [String] = []
        var seen = Set<String>()

        for alias in aliases where alias.type == type {
            let normalizedName = normalize(alias.chinese)
            let key = alias.english.lowercased()
            let isExact = normalizedName == normalizedQuery
            let isContaining = normalizedName.count > 1 && normalizedName.contains(normalizedQuery)
            let isContainedByQuery = normalizedQuery.contains(normalizedName)
            guard isExact || isContaining || isContainedByQuery else { continue }
            guard seen.insert(key).inserted else { continue }

            if isExact {
                exact.append(alias.english)
            } else if isContaining {
                containing.append(alias.english)
            } else {
                containedByQuery.append(alias.english)
            }
        }

        return Array((exact + containedByQuery + containing).prefix(8))
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
            .lowercased()
    }

    private static let builtInAliases: [Alias] = {
        // Common community translations, adapted from Aurora Launcher's
        // mcmod-name-seed.json (MIT, https://github.com/xcqm12/aurora-launcher).
        // Only names useful for searching Modrinth are included.
        AliasSeedParser.parse(seedAliases)
    }()
}

private struct AliasSeedParser {
    static func parse(_ entries: [(String, String, String)]) -> [ChineseSearchSupport.Alias] {
        entries.compactMap { chinese, english, kind in
            guard let type = ChineseSearchSupport.projectType(for: kind) else { return nil }
            return ChineseSearchSupport.Alias(chinese: chinese, english: english, type: type)
        }
    }
}

fileprivate extension ChineseSearchSupport {
    static func projectType(for kind: String) -> ProjectType? {
        switch kind {
        case "mod": .mod
        case "resourcepack": .resourcepack
        case "shader": .shader
        case "modpack": .modpack
        default: nil
        }
    }
}

// MARK: - Built-in Chinese aliases

private let seedAliases: [(String, String, String)] = [
    ("旅行者背包", "Traveler's Backpack", "mod"),
    ("精妙背包", "Sophisticated Backpacks", "mod"),
    ("物品管理器", "Just Enough Items", "mod"),
    ("机械动力", "Create", "mod"),
    ("钠", "Sodium", "mod"),
    ("锂", "Lithium", "mod"),
    ("星辉魔法", "Astral Sorcery", "mod"),
    ("植物魔法", "Botania", "mod"),
    ("匠魂", "Tinkers' Construct", "mod"),
    ("应用能源2", "Applied Energistics 2", "mod"),
    ("工业时代2", "IndustrialCraft 2", "mod"),
    ("热力膨胀", "Thermal Expansion", "mod"),
    ("沉浸工程", "Immersive Engineering", "mod"),
    ("神秘时代", "Thaumcraft", "mod"),
    ("血魔法", "Blood Magic", "mod"),
    ("拔刀剑", "SlashBlade", "mod"),
    ("虚无世界", "Nevermine", "mod"),
    ("暮色森林", "Twilight Forest", "mod"),
    ("以太", "The Aether", "mod"),
    ("时间轮回", "Time in a Bottle", "mod"),
    ("旅行地图", "JourneyMap", "mod"),
    ("小地图", "Xaero's Minimap", "mod"),
    ("JEI物品管理器", "Just Enough Items", "mod"),
    ("REI物品管理器", "Roughly Enough Items", "mod"),
    ("苹果皮", "AppleSkin", "mod"),
    ("玉", "Jade", "mod"),
    ("导引头", "WTHIT", "mod"),
    ("创造物品栏", "Creative Inventory", "mod"),
    ("简易背包", "Simple Backpack", "mod"),
    ("铁背包", "Iron Backpacks", "mod"),
    ("实用背包", "Useful Backpacks", "mod"),
    ("冒险背包", "Adventure Backpack", "mod"),
    ("旅行者之背包", "Traveler's Backpack", "mod"),
    ("饰品栏", "Curios API", "mod"),
    ("饰品", "Trinkets", "mod"),
    ("农夫乐事", "Farmer's Delight", "mod"),
    ("料理乐事", "Cooking for Blockheads", "mod"),
    ("潘马斯农场", "Pam's HarvestCraft", "mod"),
    ("静谧四季", "Serene Seasons", "mod"),
    ("星系", "Galacticraft", "mod"),
    ("高级火箭", "Advanced Rocketry", "mod"),
    ("林业", "Forestry", "mod"),
    ("铁路", "Railcraft", "mod"),
    ("建筑", "BuildCraft", "mod"),
    ("红石计划", "Redstone Arsenal", "mod"),
    ("存储抽屉", "Storage Drawers", "mod"),
    ("精致存储", "Refined Storage", "mod"),
    ("极简存储", "Simple Storage Network", "mod"),
    ("区块加载器", "ChickenChunks", "mod"),
    ("战利品", "Lootr", "mod"),
    ("天空冒险", "Sky Adventures", "mod"),
    ("更好的战斗", "Better Combat", "mod"),
    ("史诗战斗", "Epic Fight", "mod"),
    ("战斗高塔", "Battle Towers", "mod"),
    ("灾变", "Cataclysm", "mod"),
    ("冰与火之歌", "Ice and Fire", "mod"),
    ("龙之研究", "Draconic Evolution", "mod"),
    ("虚无", "Nihil", "mod"),
    ("等价交换", "ProjectE", "mod"),
    ("无尽贪婪", "Avaritia", "mod"),
    ("通用机械", "Mekanism", "mod"),
    ("通用机械附加", "Mekanism Additions", "mod"),
    ("环境科技", "Environmental Tech", "mod"),
    ("加速火把", "Torcherino", "mod"),
    ("更好的FPS", "Better Fps", "mod"),
    ("高清修复", "OptiFine", "mod"),
    ("铷", "Rubidium", "mod"),
    ("镁", "Magnesium", "mod"),
    ("铍", "Beryllium", "mod"),
    ("飞翔之路", "Flywheel", "mod"),
    ("光影前置", "Oculus", "mod"),
    ("着色器", "Iris Shaders", "mod"),
    ("实体渲染", "Entity Culling", "mod"),
    ("内存优化", "FerriteCore", "mod"),
    ("卡顿修复", "ModernFix", "mod"),
    ("网络优化", "Krypton", "mod"),
    ("连接优化", "Connectivity", "mod"),
    ("快速启动", "FastLoad", "mod"),
    ("更好的草", "Better Foliage", "mod"),
    ("动态树木", "Dynamic Trees", "mod"),
    ("更好的下界", "Better Nether", "mod"),
    ("更好的末地", "Better End", "mod"),
    ("夸克", "Quark", "mod"),
    ("戈壁", "Buzzier Bees", "mod"),
    ("蜜蜂扩展", "Buzzier Bees", "mod"),
    ("超多生物群系", "Biomes O' Plenty", "mod"),
    ("你将去的生物群系", "Oh The Biomes You'll Go", "mod"),
    ("地形生成", "TerraForged", "mod"),
    ("真实地形", "Realistic Terrain Generation", "mod"),
    ("更好的村庄", "Better Village", "mod"),
    ("村庄与掠夺", "Village And Pillage", "mod"),
    ("傀儡", "Golems", "mod"),
    ("喵呜", "Meow", "mod"),
    ("猫", "Cat", "mod"),
    ("狗", "Doggy Talents", "mod"),
    ("宠物", "Inventory Pets", "mod"),
    ("相机", "Camera Mod", "mod"),
    ("截图", "Screenshot", "mod"),
    ("地图册", "Map Atlases", "mod"),
    ("路径点", "Waystones", "mod"),
    ("传送石碑", "Waystones", "mod"),
    ("传送门", "Portal Gun", "mod"),
    ("传送", "Teleport", "mod"),
    ("末影存储", "Ender Storage", "mod"),
    ("末影接口", "Ender IO", "mod"),
    ("水力", "Water Power", "mod"),
    ("太阳能", "Solar Flux", "mod"),
    ("风力", "Wind Power", "mod"),
    ("核反应堆", "NuclearCraft", "mod"),
    ("核电工艺", "NuclearCraft", "mod"),
    ("反应堆", "Extreme Reactors", "mod"),
    ("大型反应堆", "Big Reactors", "mod"),
    ("能量转换", "Energy Converters", "mod"),
    ("管道", "Pipez", "mod"),
    ("物流", "Logistics Pipes", "mod"),
    ("漏斗", "Hopper", "mod"),
    ("抽屉", "Storage Drawers", "mod"),
    ("箱子", "Iron Chests", "mod"),
    ("铁箱子", "Iron Chests", "mod"),
    ("精妙存储", "Sophisticated Storage", "mod"),
    ("精妙核心", "Sophisticated Core", "mod"),
    ("精妙背包核心", "Sophisticated Core", "mod"),
    ("精妙背包前置", "Sophisticated Core", "mod"),
    ("背包升级", "Sophisticated Backpacks", "mod"),
    ("鞘翅", "Elytra", "mod"),
    ("翅膀", "Wings", "mod"),
    ("飞行", "Flight", "mod"),
    ("喷气背包", "Create Jetpack", "mod"),
    ("火箭背包", "Jetpack", "mod"),
    ("滑翔", "Glider", "mod"),
    ("抓钩", "Grappling Hook", "mod"),
    ("钩爪", "Hook", "mod"),
    ("跑酷", "Parkour", "mod"),
    ("爬墙", "Wall Climb", "mod"),
    ("攀爬", "Climb", "mod"),
    ("潜水", "Dive", "mod"),
    ("游泳", "Swim", "mod"),
    ("水肺", "Scuba", "mod"),
    ("温度", "Tough As Nails", "mod"),
    ("口渴", "Thirst", "mod"),
    ("饥饿", "Hunger Overhaul", "mod"),
    ("饮食", "Diet", "mod"),
    ("营养", "Nutrition", "mod"),
    ("烹饪", "Cooking", "mod"),
    ("厨房", "Kitchen", "mod"),
    ("农作", "Farming", "mod"),
    ("农业", "Agriculture", "mod"),
    ("作物", "Crops", "mod"),
    ("树木", "Trees", "mod"),
    ("伐木", "Tree Capitator", "mod"),
    ("砍树", "Tree Chop", "mod"),
    ("连锁挖矿", "Vein Mining", "mod"),
    ("连锁采集", "VeinMiner", "mod"),
    ("挖掘", "Mining", "mod"),
    ("采矿", "Mining", "mod"),
    ("锻造", "Forging", "mod"),
    ("附魔", "Enchanting", "mod"),
    ("魔法", "Magic", "mod"),
    ("法术", "Spells", "mod"),
    ("符文", "Runes", "mod"),
    ("祭坛", "Altar", "mod"),
    ("仪式", "Rituals", "mod"),
    ("占星", "Astrology", "mod"),
    ("星辰", "Stars", "mod"),
    ("月亮", "Moon", "mod"),
    ("太阳", "Sun", "mod"),
    ("天气", "Weather", "mod"),
    ("季节", "Seasons", "mod"),
    ("昼夜", "Day and Night", "mod"),
    ("怪物", "Mobs", "mod"),
    ("头目", "Boss", "mod"),
    ("精英怪", "Elite Mobs", "mod"),
    ("怪物娘", "Monster Girls", "mod"),
    ("女仆", "Maid", "mod"),
    ("酒狐", "Sake Fox", "mod"),
    ("东方", "Touhou", "mod"),
    ("东方女仆", "Touhou Maid", "mod"),
    ("原神", "Genshin", "mod"),
    ("明日方舟", "Arknights", "mod"),
    ("蔚蓝档案", "Blue Archive", "mod"),
    ("动漫", "Anime", "mod"),
    ("二次元", "Anime", "mod"),
    ("保持真实", "Stay True", "resourcepack"),
    ("信仰32x", "Faithful 32x", "resourcepack"),
    ("信仰材质", "Faithful 32x", "resourcepack"),
    ("极简风格", "Bare Bones", "resourcepack"),
    ("极简材质", "Bare Bones", "resourcepack"),
    ("更好的树叶", "Better Leaves", "resourcepack"),
    ("新鲜动画", "Fresh Animations", "resourcepack"),
    ("暗色模式", "Default Dark Mode", "resourcepack"),
    ("低火焰", "Low Fire", "resourcepack"),
    ("透明玻璃", "Clear Glass", "resourcepack"),
    ("3D材质", "3D Default", "resourcepack"),
    ("3D默认材质", "3D Default", "resourcepack"),
    ("增强原版材质", "Xali's Enhanced Vanilla", "resourcepack"),
    ("光影", "Complementary Shaders", "shader"),
    ("互补光影", "Complementary Shaders", "shader"),
    ("bsl光影", "BSL Shaders", "shader"),
    ("快速光影", "MakeUp - Ultra Fast", "shader"),
    ("光子光影", "Photon Shaders", "shader"),
    ("卡帕光影", "Kappa Shader", "shader"),
    ("体素光影", "Rethinking Voxels", "shader"),
    ("索拉斯光影", "Solas Shader", "shader"),
    ("幸福光影", "Bliss Shaders", "shader"),
    ("疯狂光影", "Insanity Shader", "shader"),
]

// MARK: - Community index

/// A larger Chinese-name index based on MC百科 metadata, distributed by
/// Aurora Launcher. It is only fetched when the built-in names do not match,
/// and cached locally so non-Chinese searches never touch it.
private actor ChineseAliasIndex {
    static let shared = ChineseAliasIndex()

    private var aliases: [ChineseSearchSupport.Alias] = []
    private var loaded = false
    private var lastFailedLoad: Date?

    func candidates(for normalizedQuery: String, type: ProjectType) async -> [String] {
        if !loaded {
            if let lastFailedLoad, Date().timeIntervalSince(lastFailedLoad) < 60 {
                return []
            }
            await load()
        }
        return ChineseSearchSupport.candidates(in: aliases, for: normalizedQuery, type: type)
    }

    private func load() async {
        if let cached = loadCache() {
            aliases = cached
            loaded = true
            return
        }

        let sources = [
            "https://mc.qlm.org.cn/moddb.json.gz",
            "https://aurora.qlm.org.cn/download/moddb.json.gz",
            "https://cdn.jsdelivr.net/gh/xcqm12/aurora-launcher@main/moddb/moddb.json.gz"
        ]

        for source in sources {
            guard let url = URL(string: source) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            request.setValue("PCL.Mac", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
                let decoded = try gzipPayload(data)
                guard let parsed = parse(decoded), !parsed.isEmpty else { continue }
                aliases = parsed
                loaded = true
                saveCache(decoded)
                return
            } catch {
                continue
            }
        }

        lastFailedLoad = Date()
    }

    private func parse(_ data: Data) -> [ChineseSearchSupport.Alias]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["entries"] as? [[Any]] else { return nil }

        var result: [ChineseSearchSupport.Alias] = []
        result.reserveCapacity(entries.count)
        for entry in entries {
            guard entry.count >= 3,
                  let chinese = entry[1] as? String,
                  let english = entry[2] as? String,
                  !english.isEmpty,
                  let type = ChineseSearchSupport.projectType(for: entry.count > 3 ? (entry[3] as? String ?? "mod") : "mod") else {
                continue
            }
            result.append(.init(chinese: chinese, english: english, type: type))
        }
        return result
    }

    private func cacheFileURL() -> URL? {
        let fileManager = FileManager.default
        guard let root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let directory = root.appending(path: "PCL-Mac").appending(path: "Cache").appending(path: "ChineseSearch")
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory.appending(path: "moddb.json")
        } catch {
            return nil
        }
    }

    private func loadCache() -> [ChineseSearchSupport.Alias]? {
        guard let url = cacheFileURL(),
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date,
              Date().timeIntervalSince(modified) < 14 * 24 * 60 * 60,
              let data = try? Data(contentsOf: url) else { return nil }
        return parse(data)
    }

    private func saveCache(_ data: Data) {
        guard let url = cacheFileURL() else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Aurora's gzip file is served as application/gzip rather than with a
    /// Content-Encoding header. Foundation can inflate the DEFLATE payload,
    /// but its decompressor expects the surrounding gzip fields and trailer
    /// to have been stripped first.
    private func gzipPayload(_ data: Data) throws -> Data {
        guard data.count > 18, data[data.startIndex] == 0x1F, data[data.startIndex + 1] == 0x8B,
              data[data.startIndex + 2] == 8 else {
            return data
        }

        let flags = data[data.startIndex + 3]
        var offset = 10
        let end = data.endIndex - 8
        func has(_ mask: UInt8) -> Bool { flags & mask != 0 }

        func skipZeroTerminated() {
            while offset < end, data[data.startIndex + offset] != 0 { offset += 1 }
            if offset < end { offset += 1 }
        }

        if has(0x04) { // FEXTRA
            guard offset + 2 <= end else { throw CocoaError(.fileReadCorruptFile) }
            let length = Int(data[data.startIndex + offset]) | (Int(data[data.startIndex + offset + 1]) << 8)
            offset += 2 + length
        }
        if has(0x08) { skipZeroTerminated() } // FNAME
        if has(0x10) { skipZeroTerminated() } // FCOMMENT
        if has(0x02) { offset += 2 } // FHCRC
        guard offset < end else { throw CocoaError(.fileReadCorruptFile) }

        let deflated = data.subdata(in: (data.startIndex + offset)..<end)
        return try (deflated as NSData).decompressed(using: .zlib) as Data
    }
}
