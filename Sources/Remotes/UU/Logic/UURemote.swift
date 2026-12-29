// UU远程 的身份。各处认 UU（感知、手势只接管它发来的操作、App 资源库里排除它）都认这里
import Foundation
import SnugCore

package enum UURemote {
    /// UU远程 主程序
    package static let bundleID = "com.netease.uuremote"
    /// 被远程时在本机注入鼠标键盘、推流、放覆盖窗口的进程
    package static let serverProcess = "UURemoteServer"

    /// 交给核心的身份：日志名「UU」让日志和抽出适配层之前逐字一样
    package static let identity = RemoteIdentity(logName: "UU", displayName: "UU远程", bundleIDs: [bundleID],
                                                injector: InjectedEventSource(executableName: serverProcess),
                                                displayRule: RemoteDisplayRule(vendor: 0x5544, products: [0x5201, 0x5202],
                                                                               numberedPrefix: "UU远程 "))
}
