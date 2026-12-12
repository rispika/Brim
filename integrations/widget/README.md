# Desktop widget integration

The SwiftPM library `BrimWidget` includes a WidgetKit configuration, provider and SwiftUI view. `BrimCore.WidgetSnapshot` writes only the timestamp, charge, limit and power connection. The provider requests a refresh every 15 minutes. WidgetKit controls the actual refresh time.

The ad-hoc DMG has no registered widget extension. To ship one, create a macOS Widget Extension in the signed app host, link the local BrimWidget product, embed the extension, and give both targets the same registered App Group entitlement. Set the Info.plist string `BrimAppGroup` in both targets to that exact identifier. Use this extension entry point.

```swift
import BrimWidget
import SwiftUI
import WidgetKit

@main
struct BrimWidgets: WidgetBundle {
    var body: some Widget { BrimWidget() }
}
```

Run `swift test --package-path app --filter SmartPowerTests` to exercise rendering and atomic snapshot I/O without signing.

桌面小组件的视图、时间线和共享快照均可用 SwiftPM 编译测试。临时签名的 DMG 不注册扩展。发布时需在正式签名的主应用中嵌入 Widget Extension，两端启用相同 App Group 并设置同名的 `BrimAppGroup` 信息项。共享文件只含采样时间、电量、上限和插电状态。
