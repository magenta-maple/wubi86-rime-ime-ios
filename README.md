# 玫枫五笔（iOS）

iOS 键盘扩展，复用桌面端同一套 `wubi86_jidian` + librime。主 App 负责安装引导、用户词、皮肤和同步设置。

## 结构

```
App/                 主 App：安装引导、用户词、设置、云同步
KeyboardExtension/   键盘扩展：按键、候选、上屏、造词
Shared/              Rime 桥接、词库、用户词、云同步、共享配置
Resources/Rime/      内置方案与词库
Vendor/              librime 静态库
web/                 隐私说明等静态页面
```

主 App 与键盘扩展通过 App Group 共享词库和登录态，键盘本身不直接发网络请求。

## 编译

```bash
xcodegen generate        # 可选，仓库已带生成好的 Wubi86RimeIME.xcodeproj
xcodebuild -project Wubi86RimeIME.xcodeproj -scheme Wubi86RimeIME -configuration Debug build
```

真机安装需要配置 Apple 开发者账号和 App Group。

## 云端同步

「设置 → 同步账号」登录门户账号，和 macOS、Windows、码表助手共用。默认请求地址是：

```
https://kylebing.cn/wubi/portal/
```

`https://kylebing.cn/wubi/` 是说明站，接口统一在 `/wubi/portal/` 下，旧地址不再兼容。
iOS 在 App「同步账号」里通过 Apple 内购买断开通云同步账号，验证邮箱后登录。其他平台仍在浏览器注册：邀请码注册 `https://kylebing.cn/wubi/manager/#/register`，或先提交申请 `/#/register-apply`。

## 支持页与隐私页

`web/` 是 App Store 用的支持页与隐私政策，线上地址是
`https://kylebing.cn/apple-app/wubi86-ios-ime/`。

页面里的 Logo、favicon、apple-touch-icon 都由 App 内的图标资源生成，不要手改：

```bash
./scripts/publish-web.sh              # 生成图片并部署到线上
./scripts/publish-web.sh --no-deploy  # 只生成到 web/assets/
```

替换 `AppLogo.imageset` 或 `AppIcon.appiconset` 后重跑脚本即可。

## 版本

版本号写在 `App/Info.plist` 和 `KeyboardExtension/Info.plist`（`CFBundleShortVersionString` / `CFBundleVersion`），
以及工程里各 target 的 `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`，四处需保持一致。
更新记录见 `CHANGELOG.md`。
