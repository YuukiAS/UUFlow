// UUFlow：通过 UU远程 使用 Mac 时，为每台控制端提供适配的专属屏幕。
// 这里只负责按启动模式组装；各模式见 LaunchMode（SnugCore）。内部 target 继续叫 Snug 以保持构建兼容。
import AppKit
import SnugCore
import SnugSystem

let receiverTrial = Bundle.main.object(forInfoDictionaryKey: "UUFlowReceiverTrial") as? Bool == true
if !receiverTrial, CommandLine.arguments.dropFirst().elementsEqual(["--workspace-self-test"]) {
    exit(MainActor.assumeIsolated { WorkspaceTrial.check() } ? 0 : 1)
}
if !receiverTrial, Bundle.main.bundleIdentifier == "com.yuukias.uuflow.trial" || CommandLine.arguments.dropFirst().first == "--keyboard-trial" {
    exit(MainActor.assumeIsolated { KeyboardTrial.run(check: CommandLine.arguments.contains("--self-test")) })
}

let mode: LaunchMode
do {
    mode = try LaunchMode.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    let remotes = MainActor.assumeIsolated { Remotes.names }
    FileHandle.standardError.write(Data("\(error)\n\n\(LaunchMode.usage(remotes: remotes))\n".utf8))
    exit(2)
}

// 独立接收试验包禁止普通启动，避免误开第二份主程序。
func launchedByThisExecutable() -> Bool {
    func executable(_ pid: pid_t) -> String? {
        var bytes = [UInt8](repeating: 0, count: Int(MAXPATHLEN))
        let count = Int(proc_pidpath(pid, &bytes, UInt32(bytes.count)))
        guard count > 0 else { return nil }
        return String(bytes: bytes.prefix(count), encoding: .utf8)
    }
    guard let local = executable(getpid()) else { return false }
    return local == executable(getppid())
}

if receiverTrial, !mode.allowedInReceiver(ownHelper: launchedByThisExecutable()) { exit(11) }

switch mode {
case .render(let target, let output):
    // 只渲染 PNG：不建 AppController、不起远控适配器、不碰屏幕和窗口
    exit(MainActor.assumeIsolated { Renderer.run(target, output: output) } ? 0 : 1)
case .dumpRemote(let name):
    exit(MainActor.assumeIsolated { Remotes.dump(name) })
case .checkRemote(let name, let hours):
    exit(MainActor.assumeIsolated { Remotes.check(name, hours: hours) })
case .probeScreens(let screens):
    // 实测用：不建 AppController、不起远控适配器，只管实验屏。虚拟屏要在跑着的 GUI 进程里才上线
    let app = NSApplication.shared
    let probe = MainActor.assumeIsolated { ScreenProbe(screens: screens) }
    app.delegate = probe
    app.setActivationPolicy(.accessory)
    app.run()
case .setMode(let display, let target):
    Log.setSink(FileLogSink(url: SnugPaths.standard.logFile, processTag: "帮手"))
    let rules = MainActor.assumeIsolated { Remotes.displayRules }
    let outcome = DisplayMode.apply(target, to: display, excluding: rules)
    Log.info("切屏幕 #\(display) 到 \(target)：\(outcome)")
    Log.flush()
    exit(outcome == .switched ? 0 : 1)
case .app, .previewScreens, .receivePilot:
    let paths = SnugPaths.standard
    Log.setSink(FileLogSink(url: paths.logFile))
    let app = NSApplication.shared
    let delegate = MainActor.assumeIsolated { AppDelegate(paths: paths, mode: mode) }
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
