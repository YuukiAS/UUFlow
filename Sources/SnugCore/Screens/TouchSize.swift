import Foundation

public enum TouchSize: String, CaseIterable, Codable, Sendable {
    case larger, standard, room

    /// 只能选当前触屏已经登记的档位。最小尺寸不足时不伪造一个更窄的档位。
    public func width(in fit: ScreenFit) -> Int? {
        switch self {
        case .larger: return fit.baseWidth
        case .standard: return fit.widths.first { $0 >= fit.baseWidth + 100 }
        case .room: return fit.widths.first { $0 >= fit.baseWidth + 200 }
        }
    }
}
