# Hide Files

Windows 桌面端的私人加密文件保险库。像资源管理器一样浏览、导入、管理文件，但所有内容都以 AES-256-GCM 加密保存在本地，文件名与目录结构只存在于加密索引中。

## 功能

- **虚拟文件夹**：文件夹树、面包屑导航、新建/重命名/移动/递归删除、搜索、排序、多选
- **导入**：文件选择、拖放或「导入文件夹」；文件夹会递归导入并保留空目录结构，同名自动追加序号；可选导入后删除源文件并清理空的源目录；支持从手机等便携设备选择（先复制到本机临时目录再加密导入，手机原件不受影响）
- **导出 / 打开**：导出明文副本；或用系统默认程序打开（解密到临时目录，锁定/退出时清理）
- **自定义存储位置**：初始化时可选择任意目录；设置中可随时移动保险库（复制 → 校验可解密 → 切换 → 可选删除旧副本）
- **位置恢复**：配置的目录不可用（移动硬盘未连接、被手动移动）时提供重新选择 / 重试 / 改用默认位置
- **安全**：主密码解锁（Argon2id）、自动锁定、修改密码、单实例运行
- **主题**：设置中可切换跟随系统 / 浅色 / 深色，偏好加密保存在保险库中
- **外部访问（可选）**：解锁期间提供本机只读 HTTP API，支持浏览、搜索和 Range 流式读取，可直接作为播放器地址
- **隐藏**：默认位于 `%LOCALAPPDATA%\HideFiles`，目录与加密块带 Hidden + System 属性

## 安全模型

| 项目 | 实现 |
|---|---|
| 内容加密 | AES-256-GCM，每 1 MiB 一块独立随机 nonce，块序号作为 AAD |
| 密钥派生 | Argon2id（64 MiB / 3 轮 / 并行度 1），约 0.3 秒 |
| 密钥层级 | 密码 → KEK；KEK 包裹随机 32 字节主密钥；主密钥加密索引与文件块 |
| 元数据 | 文件名、目录结构仅存在于加密的 `index.bin` |
| 磁盘形态 | `blobs/<32 位十六进制>`，无扩展名、无魔数，大小按 64 KiB 补齐 |

### 必须了解的限制

1. **隐藏属性只是伪装。** 资源管理器开启「显示隐藏项目」后仍能看到数据目录；加密才是真正的保护。
2. **密码无法找回。** 没有后门、恢复密钥或提示；忘记密码等于永久失去文件。
3. **改密码不重新加密文件。** v1 只重新包裹主密钥；持有旧 `vault.meta` 副本和旧密码的人仍可能解出当前数据。
4. **「打开」会产生明文副本。** 文件被解密到 `%TEMP%\HideFiles\<会话>`，锁定、正常退出和下次启动时尽力清理；被查看器占用时可能残留。
5. **导出即明文。** 导出的文件不再受本应用保护。
6. **解锁期间密钥在内存中。** 具备同等权限的进程、管理员或恶意软件可能读取。
7. **可观测性。** 保险库存在性、文件数量、补齐后大小与时间戳仍可从磁盘观察到。
8. **删除不等于安全擦除。** SSD、备份、卷影副本中的旧数据可能残留。

## 环境要求

- Windows 10/11
- Flutter 3.47.x（Dart 3.13）
- Visual Studio 2022，且必须安装 **「使用 C++ 的桌面开发」** 工作负载（含 Windows SDK 与 CMake 工具）

如果 `flutter doctor` 提示 `Visual Studio installation is incomplete`：

1. 打开 Visual Studio Installer → 修改 → 勾选「使用 C++ 的桌面开发」→ 安装
2. 重新运行 `flutter doctor`，确认 Windows 桌面项为 √

## 构建与运行

```bash
flutter pub get
flutter run -d windows
```

发布构建：

```bash
flutter build windows --release
```

产物位于 `build\windows\x64\runner\Release\`。

## 测试

```bash
flutter analyze
flutter test
```

测试覆盖：Argon2id / AES-GCM 往返与篡改检测、分块边界与 Range 解密、索引备份恢复、导入导出（含递归文件夹与空目录）、删源时机、目录环检测、同名校验、明文泄露检查、隐藏属性、自定义位置与迁移、位置恢复、外部访问 API（认证/列表/Range/HEAD/锁定失效）、主题、自动锁定与 UI 流程。

## 数据位置与格式

位置指针固定保存在 `%LOCALAPPDATA%\HideFiles\location.json`（只包含一个路径，不含任何密钥），因此即使保险库被移动到其他磁盘也能在启动时找到。实际数据位于所选基础目录下的 `vault` 子目录，默认基础目录是 `%LOCALAPPDATA%\HideFiles`：

```
%LOCALAPPDATA%\HideFiles\location.json   位置指针（可能不存在 = 使用默认位置）
<base>\                                   用户可选择的基础目录
  vault\                                  Hidden + System
    vault.meta                            明文：KDF 参数、salt、包裹后的主密钥、设置
    index.bin                             加密索引（nonce[12] || ciphertext || tag[16]）
    index.bin.bak                         原子替换期间的临时备份
    blobs\<32 hex>                        每文件一个加密块
    staging\                              导入/导出的加密暂存区
```

- 初始化时选择自定义目录 → 数据写入 `<所选目录>\vault\`。
- 设置中的「移动保险库」会先复制全部加密数据并验证能用当前主密钥解密，然后原子更新位置指针并切换；默认删除旧位置的 `vault` 文件夹，可选择保留旧副本。
- 手动把整个 `vault` 文件夹搬到别处后，可在「找不到保险库数据」页面重新选择其所在的父文件夹。
- 删除 `vault` 目录等于永久销毁保险库（不可恢复）；删除 `location.json` 只会让应用回到默认位置。

## 外部访问 API（可选，默认关闭）

在 **设置 → 外部访问** 中开启后，保险库解锁期间会在 `127.0.0.1:51745`（被占用时自动改用随机端口，设置页显示实际端口）提供只读 HTTP 接口。锁定、自动锁定或退出应用会立即停止接口。

API 密钥由主密钥经 HMAC-SHA256 派生，**从不写入磁盘**；设置页可复制或重新生成（旧密钥立即失效）。请求需携带：

```
Authorization: Bearer <密钥>
```

媒体播放器不便设置请求头时，也可以使用 `?key=<密钥>`。

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/v1/status` | 解锁状态、文件数量、根目录 ID |
| GET | `/v1/files?parentId=f_root&search=关键词` | 列出文件夹内容或全库搜索 |
| GET | `/v1/files/<id>` | 单个文件的元数据 |
| GET/HEAD | `/v1/files/<id>/content` | 解密流式读取，支持 `Range`，可直接播放 |

示例：

```bash
KEY=<设置页复制的密钥>
curl -H "Authorization: Bearer $KEY" http://127.0.0.1:51745/v1/files
curl -H "Authorization: Bearer $KEY" -H "Range: bytes=0-1048575" \
  http://127.0.0.1:51745/v1/files/<id>/content -o part.bin
```

VR Player 集成：先请求 `/v1/files` 拿到文件 `id`，再把
`http://127.0.0.1:51745/v1/files/<id>/content?key=<密钥>` 作为视频/音频地址；播放器拖动进度会触发 Range 请求，只解密需要的分块。

安全提示：接口只绑定回环地址且只读，但**任何拿到密钥的本机程序在保险库解锁期间都能读取全部文件**。只在可信环境开启，不要把密钥交给不可信的程序；不再使用时在设置中关闭。

## 项目结构

```
lib/
  core/        常量、错误、字节工具
  crypto/      Argon2id、密钥包裹、索引编解码、流式 blob 加解密
  domain/      模型、命名规则、索引操作
  storage/     路径与位置指针、meta/index/blob 存储、临时目录、Windows 原生调用
  services/    VaultService（唯一持有主密钥）、文件操作
  state/       VaultController（ChangeNotifier）
  ui/          Setup / Lock / Home / Settings
```

关键约定：

- 主密钥只存在于 `VaultService` 内，UI 与 Controller 不接触密钥。
- 锁定后整个解锁态 Navigator（含打开的对话框）被销毁，文件名不会残留在界面中。
- 所有变更操作经单一串行队列执行，索引写入采用「临时文件 → 备份 → 替换」。
