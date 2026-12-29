// 控制端表格：从 UU 窗口的界面树里认出谁在控制本机。AX 遍历在系统部分的 UUAccessibility，它只照原样抄树，
// 认哪一页、哪张表、哪几个字都在这里，所以能拿实测的界面树单独测。
// - 只认本机被控页里的表：和「本机被控中」标题直接挂在同一个元素下的那张（UU 4.46.0 实测）。
//   点开同账号的另一台设备时，详情页里也有一张一模一样的表，列的是控制那台设备的人：同一个账号的两台 Mac，
//   手机连其中一台，另一台的 UU 停在它的详情页，就被当成本机被控、加了 Snug 的屏（issue #12）。
//   左边栏顶上也有一张「本机被控中」小卡片，本机被控时一直在，所以只看窗口里有没有这几个字不够：
//   本机被电脑连着、底下还停着别的设备的详情页时，那页的手机会混进来
// - UU 只在被控时才显示这张表，没有「无人」的空态：没被控时界面上什么都不显示，
//   首页、错误页的行，以及远程协助、副屏模式的行，也都不是这里要找的控制端。
//   所以只有认出控制端才算证据，没认出不等于没人（issue #1：主窗口停在首页时，正常远程 60 秒后被误判断开）
import Foundation
import SnugCore

/// UU 窗口里的一个界面元素：辅助功能树照原样抄下来，只分出认控制端用得上的几种
package struct UUElement: Equatable, Sendable {
    package enum Kind: Equatable, Sendable {
        /// 静态文字
        case text(String)
        case image(String)
        case table
        case row
        case other
    }

    package var kind: Kind
    package var children: [UUElement]

    package init(_ kind: Kind, _ children: [UUElement] = []) {
        self.kind = kind
        self.children = children
    }
}

package enum ControllerTable: Equatable, Sendable, CustomStringConvertible {
    /// 没授权、UU 没在运行、没有窗口、遍历超限、读得太慢
    case unreadable
    /// 窗口读得到，但没认出控制端行
    case unrecognized
    /// 认出的控制端名称：按表格里的顺序，不为空
    case shown([String])

    /// 同一父节点下的设备图标紧邻名称。禁止把工具栏、其它详情页或重复名称拼成证据。
    static func platform(for names: [String], in windows: [UUElement]) -> KeyboardMode? {
        guard names.count == 1, let name = names.first else { return nil }
        var matches: [String] = []
        func visit(_ element: UUElement) {
            let nodes = element.children
            for i in nodes.indices where nodes[i].kind == .text("全部设备") {
                for j in nodes.indices.dropFirst(i + 1) {
                    if nodes[j].kind == .image("home device assistance icon") { break }
                    if nodes[j].kind == .text(name) {
                        guard case .image(let icon) = nodes[j-1].kind else {
                            matches.append("")
                            continue
                        }
                        matches.append(icon)
                    }
                }
            }
            nodes.forEach(visit)
        }
        windows.forEach(visit)
        guard matches.count == 1 else { return nil }
        switch matches[0] {
        case "icon device win 20 on", "icon device win 20 off",
             "icon device windows 20 on", "icon device windows 20 off": return .windows
        case "icon device macos 20 on", "icon device macos 20 off": return .mac
        default: return nil
        }
    }

    package static func platform(in windows: [UUElement]) -> KeyboardMode? {
        let rows = windows.flatMap(localTables).flatMap(\.rows).map(\.texts).filter { $0.contains(controlMark) }
        guard rows.count == 1 else { return nil }
        return platform(for: ControllerTable(rows: rows).names, in: windows)
    }

    /// 本机被控页的标题
    package static let pageTitle = "本机被控中"
    /// 控制端行带的连接方式。只认「远程控制」，远程协助、副屏模式的行不算
    static let controlMark = "远程控制"
    /// 控制端行里的连接时长，比如「连接时长 00:10」，不是名字
    static let durationPrefix = "连接时长"

    /// windows：UU 每个窗口的界面树
    package init(windows: [UUElement]) {
        // 日志摘要沿用去重规则；原生路由保留重名行，让多行安全旁路。
        let rows = windows.flatMap(Self.localTables).flatMap(\.rows).map(\.texts).filter { $0.contains(Self.controlMark) }
        let names = rows.flatMap { ControllerTable(rows: [$0]).names }
        // 残缺的另一行不能让第一行成为唯一可信身份。
        self = names.isEmpty || names.count != rows.count ? .unrecognized : .shown(names)
    }

    /// 远程已经发生、左侧有「本机被控中」卡片，但详情表格收着：系统层可以只点开这张本机卡片，再沿用同一套表格识别。
    package static func shouldRevealLocalPage(windows: [UUElement]) -> Bool {
        localCardActive(windows)
    }

    /// 只认本机侧栏内紧挨标题的正数提示。它只能证明连接在场，不能代替控制端名称或平台。
    package static func localCardActive(_ windows: [UUElement]) -> Bool {
        var headings = 0
        var confirmed = false
        func inspect(_ node: UUElement) {
            let children = node.children
            headings += children.filter { $0.kind == .text(pageTitle) }.count
            if let i = children.firstIndex(where: { $0.kind == .text(pageTitle) }), i + 1 < children.count,
               case .text(let status) = children[i+1].kind, status == "当前有 1 台设备正在控制此电脑",
               children.filter({ child in
                   guard case .text(let value) = child.kind else { return false }
                   return value.hasPrefix("当前有") && value.hasSuffix("台设备正在控制此电脑")
               }).count == 1,
               let devices = children.lastIndex(where: { $0.kind == .text("我的设备") }), devices > i+1,
               children.dropFirst(devices+1).contains(where: { $0.kind == .text("全部设备") }) { confirmed = true }
            children.forEach(inspect)
        }
        windows.forEach(inspect)
        return headings == 1 && confirmed && windows.flatMap(localTables).isEmpty
    }

    /// 和「本机被控中」标题直接挂在同一个元素下的表格
    private static func localTables(in element: UUElement) -> [UUElement] {
        let here = element.children.contains { $0.kind == .text(pageTitle) } ? element.children.filter { $0.kind == .table } : []
        return here + element.children.flatMap(localTables)
    }

    /// rows：每一行里的全部静态文字，按界面上的顺序
    init(rows: [[String]]) {
        var names: [String] = []
        for texts in rows where texts.contains(Self.controlMark) {
            let name = texts.first { $0 != Self.controlMark && !$0.hasPrefix(Self.durationPrefix) && !$0.isEmpty }
            if let name, !names.contains(name) { names.append(name) }
        }
        self = names.isEmpty ? .unrecognized : .shown(names)
    }

    /// 认出的控制端；读不到、没认出时为空
    package var names: [String] {
        if case .shown(let names) = self { names } else { [] }
    }

    package var description: String {
        switch self {
        case .unreadable: "读不到"
        case .unrecognized: "未识别"
        case .shown(let names): names.joined(separator: ",")
        }
    }
}

private extension UUElement {
    /// 里面的行（含自己）
    var rows: [UUElement] { (kind == .row ? [self] : []) + children.flatMap(\.rows) }

    /// 里面的全部静态文字，按界面上的顺序
    var texts: [String] {
        let own: [String] = if case .text(let text) = kind { [text] } else { [] }
        return own + children.flatMap(\.texts)
    }

    func contains(text wanted: String) -> Bool {
        if kind == .text(wanted) { return true }
        return children.contains { $0.contains(text: wanted) }
    }
}
