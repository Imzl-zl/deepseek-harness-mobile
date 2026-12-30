# 发版（插件 + APK）

推一个 `v*` 标签，`.github/workflows/release.yml` 出两个产物并挂到 GitHub Release：
`dsh-mobile-connector-<version>.tgz` 与 `dsh-mobile-<tag>.apk`。

## 1. 版本号在哪

- 插件：`connector/package.json` 的 `version`（打包名与它一致）。
- App：[manifest](<app/pubspec.yaml>) 声明版本与基础 build number；CI 用 `--build-name="${tag#v}"` 与 `--build-number=$GITHUB_RUN_NUMBER` 覆盖基础值。`--split-per-abi` 后的实际 APK versionCode 由锁定 Flutter SDK 添加 ABI 偏移，不能拿它与基础计数直接比较。
- 标签：`v1.2.3`（不要带 `v` 以外的修饰）。

## 2. 签名（Android 必须，开源项目也一样）

Android 要求所有 APK 都带签名。"开源不签名"是误会：开源项目一般由维护者**自己**签，
把密钥放进 CI Secrets；F-Droid 则是用它自己的密钥重新构建并签名。**debug 签名的包
能装，但换机器/换 CI 就签名不一致，装不上更新**，所以只适合试用。

### 生成一次（脚本，口令不进命令行）

```powershell
pwsh -File app/tools/android-signing.ps1                 # 生成密钥 + key.properties
pwsh -File app/tools/android-signing.ps1 -SetSecrets      # 顺手写四个 GitHub Secrets
```

脚本做的事：读口令（`Read-Host -AsSecureString`，只活在这一个进程里）→ 用
`keytool -storepass:env` 生成 `app/android/app/release.jks` → 写 `app/android/key.properties`
（本机 `flutter build apk --release` 用）→ 打印证书摘要 → 可选地把四个 Secrets 写进仓库。
两个产物都在 `.gitignore` 里；提交前 `git status` 看一眼。

手动等价命令（不想跑脚本时）：

```bash
keytool -genkeypair -v -keystore app/android/app/release.jks -alias dsh-mobile \
  -keyalg RSA -keysize 4096 -validity 36500
```

**这个文件丢了，就再也无法覆盖升级**（用户只能卸载重装）。备份两处：密码管理器 + 离线。

| Secret | 内容 |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | `release.jks` 的 base64 |
| `ANDROID_STORE_PASSWORD` | keystore 口令 |
| `ANDROID_KEY_PASSWORD` | key 口令（一般同上） |
| `ANDROID_KEY_ALIAS` | `dsh-mobile` |

### CI 怎么用

`release.yml` 的"写入签名配置"一步：有 `ANDROID_KEYSTORE_BASE64` 就把密钥解码到
`app/android/app/release.jks` 并写 `app/android/key.properties`；没有就跳过。
`app/android/app/build.gradle.kts` 里 `key.properties` 存在就用 release 签名，否则退到 debug。

本机想验证签名构建：把 `.jks` 放到 `app/android/app/`，在 `app/android/` 写
`key.properties`（`storeFile=release.jks` + 三个口令），然后 `flutter build apk --release`。
两个文件都在 `.gitignore` 里。

## 2.5 发布插件到 npm

包名 **`dsh-mobile-connector`**（不带 scope：与本仓其他插件包 `dsh-*` 一致，也不需要建 npm 组织）。
`connector/package.json` 已去掉 `private`，`publishConfig.access = public`，`prepack` 先构建。

### 首次发布：staged publish（不需要命令行 OTP）

npm 的**可信发布（OIDC）不能发一个新包的第一个版本**（[npm/cli#8544](https://github.com/npm/cli/issues/8544)）。
但 npm 现在有 **staged publish**：`npm stage publish` 不需要终端里的 6 位 OTP，
发布后**在网页上审批**（那一步用 2FA/安全密钥）即可。账号只有安全密钥（WebAuthn）时，
这是唯一顺畅的引导路径（本包 0.0.0-stage 与 0.1.0 就是这么发的）。

### 然后：配可信发布，之后 CI 全自动

https://www.npmjs.com/package/dsh-mobile-connector/access → Add Trusted Publisher：
Publisher `GitHub Actions`、organization or user `Imzl-zl`、repository
`deepseek-harness-mobile`、workflow filename `publish-connector.yml`，勾 **Allow npm publish**。
建好是 `Pending validation`，**用一次 OIDC 发布即转 `Valid`**（本仓用 0.1.1 验的）。

### 之后每次发版

改 `connector/package.json` 的 `version` → `git tag connector-vX.Y.Z` → push。
流水线校验 `标签 == version`，用 OIDC 发布并带 **provenance（SLSA v1）**，不需要任何 token。

**两个标签都会触发发布**（`v*` 与 `connector-v*`），这是故意的：只推 `v*` 时 Release 有产物、
npm 却停在旧版是踩过的坑（2026-11-02）。两条 run 由 `concurrency` 串行；判据是
"npm 上有没有这个版本" —— 前置查一次，`npm publish` 失败后再重查 30 秒，版本已在就算成功
（registry 读有传播延迟，见 `docs/adr/0384-publish-idempotency-tolerates-registry-lag.md`）。

## 3. 插件包与宿主版本线

`connector` 是 DSH 插件（`dsh.bundle.patch` 指向 `cordis.patch.yml`），发版产物就是
`pnpm pack` 出来的 `.tgz`。

### 版本矩阵

| 插件版本 | `engines.dsh` | 服务对象 | 维护状态 |
|---|---|---|---|
| `0.1.40` | `>=0.4.0-rc.1 <0.5.0-0` | DSH 0.4 线（真实宿主探针覆盖 `0.4.0-rc.1` / `rc.2`，隔离 npx web 真机实测 `rc.1`，同线后续版本先放行） | 当前发布：DSH 0.4 RC1 任务可见性与 `description` 透传、`WorkspaceFiles` 绝对 `WorkspaceLocation` 迁移、四个 `workspace-file/*` 错误码；devDeps 基线 `0.4.0-rc.1`（Cordis `4.3.0` / Schemastery `3.21.0`）；含 `0.1.39` 的插件中心、forge 徽标与键盘让位；见 `docs/adr/0419-connector-dsh-04-rc1.md` |
| `0.1.39` | `>=0.3.0-rc.4 <0.5.0-0` | DSH 0.3.0-rc.4+ 与 0.4 线（实测 rc.4 / rc.5 / 0.4.0-alpha.1，覆盖后续 0.3.x 与 0.4.x） | 已发布：插件中心第一竖切、会话行 forge 徽标、Android 键盘让位；列表行 worktree 投影双键兼容（rc.4/rc.5 `forgeWorktree` + 0.4.0 `sessionWorktree`）、devDeps 基线抬到 `0.4.0-alpha.1`；当前版本线已被 `0.1.40` 收窄，0.3.0-rc.4+ 与 0.4 alpha 继续使用本版；见 `docs/adr/0418-connector-dsh-040-compat.md` |
| `0.1.38` | `>=0.3.0-rc.1 <0.4.0-0` | DSH 0.3 线（实测 rc.1 / rc.2 / rc.3 / rc.4，覆盖后续 0.3.x） | 上一版：会话历史入口改走 `SessionController.events`（`page` 别名已被宿主 master 删除）；宿主探针矩阵补 `0.3.0-rc.4`，会话面方法集改由适配层源码抽取 |
| `0.1.37` | `>=0.3.0-rc.1 <0.4.0-0` | DSH 0.3 线（实测 rc.1 / rc.2 / rc.3） | 更早：构建基线升至 `0.3.0-rc.3`，移除 `0.2.2-rc.5` 旧模型目录分支；新增 `attachment.read`（会话图片 `thumb`/`preview` 两档，方法面 58）；电脑端插件弹框 Crisp Ocean Craft v3 重构 |
| `0.1.36` | `=0.2.2-rc.5 \|\| =0.3.0-rc.1 \|\| =0.3.0-rc.2` | DSH 0.2.2-rc.5 与 0.3 rc.1/rc.2 过渡版 |

> 0.1.36 曾用于验证 rc5 与 rc1/rc2 双轨，已发布并已由 0.1.37 取代；DSH 0.2.2 线用户停留在 `0.1.35`。
| `0.1.35` | `>=0.2.2-rc.5 <0.2.3-0` | DSH 0.2.2 线（rc.5 起） | 性能补丁：续接只定位缺失后缀，anchor 只读 metadata、正文单次展开；协议、权限与订阅生命周期保持 |
| `0.1.34` | `>=0.2.2-rc.5 <0.2.3-0` | DSH 0.2.2 线（rc.5 起） | 跨网 P2P 直连（`enableP2p` + `caps.p2p` + `p2p.negotiate` 方法面 57），含真机修掉的三处（双栈 socket 发 IPv4 要 mapped 形式 / STUN 域名解析 / 换腿后的重复触发） |
| `0.1.33` | `>=0.2.2-rc.5 <0.2.3-0` | DSH 0.2.2 线（rc.5 起） | 当前补丁线：抬到 rc.5 —— 子代理 `prompt` 请求去掉 `parentSessionId`/`mode`，直接子级改读投影 |
| `0.1.32` | `>=0.2.2-rc.1 <0.2.3-0` | DSH 0.2.2 线 | 上一补丁：工作区行改名 / 删除（`workspace.rename` / `workspace.delete`） |
| `0.1.31` | `>=0.2.2-rc.1 <0.2.3-0` | DSH 0.2.2 线 | 上一补丁：配对取消/即时反馈、稳定安装码、设备批提交与名册状态 |
| `0.1.30` | `>=0.2.2-rc.1 <0.2.3-0` | DSH 0.2.2 线 | 上一补丁：此刻全部局域网 IPv4，出码入口为插件面板 |
| `0.1.29` | `>=0.2.2-rc.1 <0.2.3-0` | DSH 0.2.2 线 | 已被 0.1.30 取代（出码地址是监听启动快照、且只报一条；带 `/dsh-mobile-pair` 命令） |
| `0.1.28` | `>=0.2.2-rc.1 <0.2.3-0` | DSH 0.2.2 线 | 已淘汰（出码只报活着的路；命令面仍是两条白名单、无技能段） |
| `0.1.26` | `>=0.2.2-rc.1 <0.2.3-0` | DSH 0.2.2 线 | 已被 0.1.27 取代（缺 `daysFailed`） |
| `0.1.25` | `>=0.2.2-rc.1 <0.2.3-0` | DSH 0.2.2 线 | 已被 0.1.26 取代（缺 `daysFailed`） |
| `0.1.24` | `>=0.2.2-rc.1 <0.2.3-0` | DSH 0.2.2 线 | 已淘汰（支持窗口只留当前线 + 上一条） |
| `0.1.20` | `>=0.2.1-rc.5 <0.2.2` | DSH 0.2.1 线 | 冻结：只修致命问题 |

历史版本仍按各自不可变清单或区间声明。宿主按 `engines.dsh` 在加载前判定（`plugin-manager` 的
`listVersions` 给每个版本标 `incompatible`，`plugin-market` 的 `defaultVersion` 取「最高兼容版」）。

`0.1.40` 起按标准 0.4 线 SemVer 区间 `>=0.4.0-rc.1 <0.5.0-0` 声明；`0.1.39` 曾用 `>=0.3.0-rc.4 <0.5.0-0`（覆盖 0.3.0-rc.4+ 与 0.4 线）；`0.1.37`–`0.1.38` 是 `>=0.3.0-rc.1 <0.4.0-0`；`0.1.36` 是曾同时覆盖 rc5 与 0.3 的已发布过渡例外。
DSH 的判定发生在加载前（`packages/boot/app-boot/src/plugin-compatibility.ts:57-61`），装上去再分支已经晚了。

`0.1.20` 的上界是旧写法 `<0.2.2`：`includePrerelease` 下它放行整条 0.2.2 预发布线
（实测 `0.2.2-alpha.2` / `0.2.2-rc.1` 都判兼容，只有正式版 `0.2.2` 被拒）。上界一律写
`<X.Y.Z-0`。

### 支持窗口

当前源码版本 `0.1.40` 聚焦 DSH 0.4 线：`>=0.4.0-rc.1 <0.5.0-0` 放行 `0.4.0-rc.1` 起的后续 0.4 RC、正式版和
同线预发布版本。未验证的 0.4 版本先不在加载前拦截，由真实宿主探针和运行期错误暴露兼容性问题；跨到 0.5
预发布或正式版仍被拒绝。已发布的 `0.1.39` 继续服务 DSH `0.3.0-rc.4+` 与
`0.4.0-alpha.1`，不再跨大版本保留 `0.2.2` 兼容分支（DSH 0.2.2 用户停留在不可变版本 `0.1.35`）。
取舍见 `docs/adr/0419-connector-dsh-04-rc1.md`（沿革见 `docs/adr/0418-connector-dsh-040-compat.md`、
`docs/adr/0410-connector-dsh-03-semver-range.md`）。

### 抬线 playbook

1. 读 DSH 仓库 `docs/upgrade-guide/<新版本>/*` 的全部条目，逐条判命中 / 不命中，
   命中项写进决策笔记。
2. 三处同步更新：`peerDependencies`、`devDependencies`、`engines.dsh` 区间或白名单；
3. `pnpm exec tsc --noEmit && pnpm build && pnpm test`；
   `tests/manifest-compat.test.ts` 机械判定 `engines.dsh` 与 DSH peer range 都等价于 `>=0.4.0-rc.1 <0.5.0-0`。
4. `node tools/verify-host-compat.mjs`：安装声明区间内的真实 DSH 包（当前 `0.4.0-rc.1` / `rc.2`），验证加载前准入、模型目录服务迁移、Session / Workspace / Subagent 控制器与投影 API，以及 `WorkspaceFiles.list/read` 的 `WorkspaceLocation` 类型声明。此探针不启动完整 profile、Gateway 或 RPC 端到端。
5. **真实宿主 e2e**：在受支持的宿主版本安装本包，跑 `node tools/verify-forge-host.mjs` 与
   `node tools/verify-plugin-center-host.mjs`（`DSH_BIN` 可指向指定版本的 `dsh`），验插件挂载、管理面、设置与
   `forgePanel` 接线；并做一次隔离 `DSH_HOME` 下的 npx web 进程 + 真机配对验收（文件页、任务面）。
   单测与包级探针不覆盖 profile/Gateway 完整接线；它们通过不能替代此项真实宿主验收。
6. 发布新插件版本；已发布历史插件版本保持不可变。

## 3.5 三个 APK：按 ABI 拆开（该下哪个）

Flutter `3.41.9` 的实际拆包 code 为 `ABI_VERSION × 1000 + 基础 buildNumber`；SDK 来源是 `packages/flutter_tools/gradle/src/main/kotlin/FlutterPlugin.kt:607–626`、`FlutterPluginConstants.kt:37–42`，ARM32/ARM64/x86_64 分别为 1/2/4。同架构升级比较实际 APK code，同时校验证书和应用 ID。发布基础号 26 的 ARM64 code 是 2026；基础号 27 的三架构 code 预期 1027/2027/4027，必须由产物读取确认，不手工再次加偏移。

`release.yml` 用 `flutter build apk --release --split-per-abi`，一次出**三个**文件：

| 文件 | 谁的手机 | 体积（v0.2.16 实测） |
|---|---|---|
| `dsh-mobile-<tag>-arm64-v8a.apk` | **2017 年之后的安卓机都选这个**（几乎所有人） | **28.7 MB** |
| `dsh-mobile-<tag>-armeabi-v7a.apk` | 32 位的老机 / 低价入门机 | 25.0 MB |
| `dsh-mobile-<tag>-x86_64.apk` | 电脑上的安卓模拟器 | 31.2 MB |

> 实测口径：**CI 的 `--split-per-abi` 产物**（v0.2.16，`gh release view --json assets` 的字节数）。
> 通用包是 **78.8 MB**（v0.2.15 实测）⇒ 下载量 **78.8 → 28.7（-64%）**。
>
> **别用本机 `--target-platform android-arm64` 那个数当发货体积**：同代码那样量出来是
> 41.4 MB（拆开的三个包各自仍带同一份 dex + 资源，但非拆包构建会把别的 ABI 的资产留在里面）。
> 要填这张表，就读 Release 资产的字节数；本机量只适合看趋势。

**为什么要拆**：通用包会把三份 Flutter 引擎都塞进同一个文件（v0.2.15 实测 **75.14 MB**），
而每台手机只会用其中一份 —— 另外两份是白下的下载量。

**选错了会怎样**：安卓会直接报「应用未安装」，**不会装坏**。改下对的那个重装即可。

**要不要同时留一个通用包**：不要。那样 75 MB 那份还是会被一部分人下到，
而它换来的只是“发布页少一次选择”。三个包各自都完整，没有兜底需求。

**升级路径**：App 的「App 版本」那一行点一下会查 `releases/latest`，并且**自己按 ABI
挑包**（`core/app_update.dart` 的 `apkAssetFor`：先找 `-<abi>.apk`，没有才退任意 `.apk`），
下载交给系统 `DownloadManager`（落到 `Downloads/`，完成通知点开即安装）。
所以拆包之后**用户不需要在发布页里自己选**；认不出 ABI 时才退到"复制下载链接"。

改了发布物命名就要回头看那条判据：`release.yml` 拼的是
`dsh-mobile-${GITHUB_REF_NAME}-${abi}.apk`，而 App 侧匹配的是后缀 `-<abi>.apk`。

取舍与代价见 `docs/adr/0347-split-apk-per-abi.md`
（其中"App 不认资产名"那一段已被
`docs/adr/0372-version-row-checks-and-downloads.md` 取代）。

## 4. 本地先跑一遍门禁

```bash
node protocol/verify-fixtures.mjs && node protocol/verify-loopback.mjs && node protocol/verify-vectors.mjs
cd relay && pnpm typecheck && node --test
cd connector && pnpm exec tsc --noEmit && pnpm build && pnpm test
cd app && dart analyze --fatal-infos lib test integration_test && flutter test
```

CI（`.github/workflows/ci.yml`）跑的是同一组命令；标签构建前它必须绿。

**APK 的构建产物体积没有门禁**（不同 ABI 差别大、且随依赖变）。要盯体积就本地跑
`flutter build apk --release --split-per-abi --analyze-size` 看报告 —— 它只出报告，不改结论。

## 4.5 撤回发行与数据恢复

App 使用 `credentials_v2` 后，旧 APK 不能读取新凭据格式；不可通过卸载/清数据来“修复”，也不承诺直接降装旧版能保留配对。

- **发行曝光回退**：若当前发行校验失败或集中反馈异常，将该 GitHub Release 标记为 prerelease/非 latest，并将 npm 的 latest 指回上一连接器版本；保留已有版本和资产，不改写 npm 已发内容。以下命令需 GitHub 仓库发布权限和 npm 包维护身份；未取得 npm 维护凭据时不得宣称 dist-tag 已回退。发行控制撤回不迁移设备数据，例如：

  ```powershell
  gh release edit v0.2.24 --prerelease --latest=false
  npm dist-tag add dsh-mobile-connector@0.1.30 latest
  ```

- **已升级用户的数据恢复**：保持应用数据不动，发行相同证书、更高 versionCode 且保留 v2 安全存储读写的前滚修复包。发行曝光回退不能回退设备上的存储迁移；不把未经真机验证的数据逆迁移宣称为可用回滚。
- 签名不一致、任一 ABI 资产缺失、CI/release/npm 失败均不宣称发行完成。已知真机/真实 GUI 缺口在 Release notes 明示，是否公开由维护者明确决定。

## 5. 上线这一步之后

- 中转与插件是**独立升级**的：中转先升、插件后升（`?id=` 必带，旧连接器会被 403）。
- App 升级只看 `versionCode`（CI 用 run number，单调递增）。下载哪个包见 §3.5。
