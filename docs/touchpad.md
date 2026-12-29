# Windows 触控板观察

独立程序 `UUFlowTouchpad.exe` 只统计方向和报告数量。日常托盘不启动它。原有点击、滚动、缩放、三指和四指仍由 Windows 处理。观察程序没有发送或屏蔽动作的接口，不能用统计值证明 Mac 已执行动作。

## 在目标机上核对

1. 先在设备管理器确认触控板型号、驱动来源和版本，在「设置 → 蓝牙和设备 → 触摸板」确认三指、四指的现有分配。无需修改设置。不要提供序列号、设备实例路径或窗口内容。
2. 按 [Windows 构建说明](thinkpad.md) 构建。在输出目录执行 `./UUFlowTouchpad.exe --observe-30s`。主包和这个可选程序各有自己的校验值。无参数或错误参数返回 2，不注册采集。
3. 观察器没有窗口。将用于测试的普通窗口置前，先轻点并完全松开一次。依次做三指左、右、上、下，每次完全抬起。预期各方向增加一次。另起一轮做四指、点击、两指滚动和缩放，预期方向均为零。三指滑动中切换前台或拔下设备，原动作应作废。切回后重新轻点、松开再试。
4. 正常结束或在本控制台用 Ctrl+C 结束。检查本机手势仍按原设置工作。程序没有常驻项，回退时不再启动即可。

## 如何读结果

- `precision=readable` 表示 Windows 返回了可解析的触控板描述和至少四触点的能力。`reports` 是已解码的 HID 报告数，`frames` 是完整有效帧数。混合传输的一帧可能有多份报告。`four_or_more` 计报告，不计手势。
- `unknown` 包括没有设备句柄、驱动不返回最大触点数和不支持的描述。`invalid` 包括残帧、异常时序和触点身份不符。尚未收齐的报告在设备拔出、失焦或观察结束时计一次无效。四指中途坏帧或缺指时，先完全抬手。若下一次滑动仍未计数，停一下，轻点一次并松手再试。无有效帧时退出 9，驱动阻塞触发进程期限时退出 10。启动、注册和清理故障返回其他非零值。不能据此断定机器没有触控板。
- `sent=0` 应始终成立。方向阈值为各轴逻辑范围的 12%，主方向位移需超过另一轴的两倍。只在三根手指同向、触点连续且全部抬起后计数。程序不保存坐标、按键、窗口或设备身份。

[Windows 触控板集合](https://learn.microsoft.com/en-us/windows-hardware/design/component-guidelines/touchpad-windows-precision-touchpad-collection)定义触点与能力报告。[Raw Input](https://learn.microsoft.com/en-us/windows/win32/api/winuser/ns-winuser-rawinputheader) 可能不给出设备句柄。[系统手势控制接口](https://learn.microsoft.com/en-us/windows/win32/input-precisiontouchpad/touchpadgesturescontroller)有前台进程限制。UU 处于前台时，后台托盘尚未证明能独占并可靠归还系统手势。三指左右切换空间、向上打开 Mission Control、向下打开 App Exposé 的双端执行数仍待验证。
