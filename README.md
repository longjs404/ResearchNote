# ResearchNote · 科研会议笔记本

一个长期使用的个人科研笔记本：开会时快速记录，平时随手存想法和问题；下次见到某个人或推进某个课题时，能找回上次谈了什么、决定了什么、还有什么没解决。
Windows 电脑和安卓手机共用一套代码，数据经 **阿里云 OSS** 和 **Tailscale 上的 Hub** 同步，可选端到端加密；可以调用多家大模型做总结。

| 组成 | 运行在哪里 | 作用 |
|---|---|---|
| `app/` ResearchNote 应用（Flutter） | Windows 电脑、安卓手机 | 会议速记、随手记、人物档案、课题层级、问题与行动、搜索、AI 总结；本机 SQLite，离线可用 |
| `hub/` ResearchNote Hub（Dart 命令行，`ResearchNoteHub.exe`） | 24 小时开机的那台电脑（口袋盘电脑） | 保存同步数据（只存密文），经 Tailscale 提供给手机和其他电脑，并与 OSS 互相镜像 |
| `packages/rn_sync/` | 应用和 Hub 共用 | OSS V4 签名客户端、Hub 服务端与客户端、加密、连接码、镜像 |

## 安装

最新安装包在仓库的 **Releases → latest**（每次推送到 main 自动打包，测试全部通过才会发布）：

- `ResearchNote-Setup-x.y.z.exe`：Windows 安装包（装到当前用户目录，不需要管理员权限）
- `ResearchNote-x.y.z-portable.zip`：Windows 免安装版（解压即用，数据存在 exe 旁边的 `data` 文件夹，可放 U 盘）
- `ResearchNote-x.y.z-N.apk`：安卓手机安装包
- `ResearchNoteHub-x.y.z.zip`：Hub，解压到口袋盘电脑任意位置

安装包没有做付费代码签名，Windows 可能提示“Windows 已保护你的电脑”，点“更多信息”→“仍要运行”。

## 第一次使用

1. 打开应用，在 **设置** 里改“我的名字”。
2. **课题**：按“研究方向 → 具体项目 → 子课题”建几个；**人物**：建课题组成员和合作者，填别名（如“林老师、Lin”），会上 `@林老师` 就能认出来。
3. 开会时点 **新会议**：选类型（组会、一对一、学术会议……），会自动给出建议的主题框，也可以自定义；选了参会人和项目，会列出与他们有关的**未决问题**，勾选的带入本次议程。
4. 会议页底部是速记框：先选类型（记录 / 想法 / 问题 / 决定 / 行动），回车保存。`@人物` `#项目` 自动关联。
5. 走路时想到问题：首页 **记问题**，写“@林老师 雨量站日累计用哪个时区？”就进了林老师的“待问”。

## 同步：OSS + Tailscale 中转

所有设备都保存完整数据，断网照常记录；联网后把“改动”打包推到远端，再拉回别的设备的改动合并。远端只是一个存放加密文件的地方，**不需要服务器上跑任何合并逻辑**。

| 方式 | 需要什么 | 适合 |
|---|---|---|
| **阿里云 OSS** | 自己的存储桶（每月几分钱到一元） | 任何网络下都能同步；手机不用开 VPN |
| **Hub（经 Tailscale）** | 口袋盘电脑运行 `ResearchNoteHub.exe`，设备装 Tailscale | 数据存在自己的电脑上；局域网和 Tailscale 下很快 |
| 两个都开 | 上面两样 | 推荐：Hub 自动与 OSS 互相镜像，只开 OSS 的手机和只连 Hub 的电脑也能互通；任何一边坏了都能从另一边恢复 |

### 1. 开通 OSS（可选但推荐）

1. 打开 <https://oss.console.aliyun.com/>，创建 Bucket：名称全网唯一（如 `longjs-researchnote-7k3`），地域选近的（如华北2 北京），**读写权限：私有**。记下 Endpoint，例如 `oss-cn-beijing.aliyuncs.com`。
2. 打开 <https://ram.console.aliyun.com/> → 用户 → 创建用户（勾选“永久 AccessKey 访问”），复制 AccessKey ID 和 Secret。
3. 权限策略 → 创建权限策略 → 脚本编辑，把 `你的Bucket名` 换成上面的名称，然后给这个用户添加该策略：

   ```json
   {
     "Version": "1",
     "Statement": [
       {
         "Effect": "Allow",
         "Action": ["oss:PutObject", "oss:GetObject", "oss:DeleteObject", "oss:ListObjects"],
         "Resource": ["acs:oss:*:*:你的Bucket名", "acs:oss:*:*:你的Bucket名/*"]
       }
     ]
   }
   ```

   已经给 HydroSpeak 建过 Bucket 和 RAM 用户的，可以直接复用，ResearchNote 默认放在 `researchnote/` 前缀下，互不干扰。
4. 在电脑上的 ResearchNote：**设置 › 同步 › 阿里云 OSS**，填 Endpoint、Bucket、AccessKey，点“测试 OSS”。

### 2. 运行 Hub（经 Tailscale）

1. 解压 `ResearchNoteHub-x.y.z.zip`，双击 `ResearchNoteHub.exe`。第一次运行会在旁边生成 `ResearchNoteHub.json`（随机令牌），窗口里显示 Tailscale 地址、令牌、**连接码和二维码**。Windows 防火墙询问时，专用网络和公用网络都允许。
2. 开机后台自启：在 exe 所在文件夹打开命令行运行 `ResearchNoteHub.exe --startup-on`（取消：`--startup-off`）。后台运行时日志写在 `hub.log`。
3. 让 Hub 与 OSS 镜像：编辑 `ResearchNoteHub.json` 的 `oss` 一节（字段同上），重启 Hub。
4. 也可以不用单独的 exe：在电脑上的 ResearchNote 里 **设置 › 本机 Hub** 打开开关（应用开着时有效）。两种方式用同一个端口，选一种。

### 3. 其他设备一次连好：连接码

在已经设置好的电脑上：**设置 › 同步 › 显示本机连接码**（或 Hub 窗口里的二维码）。手机：**设置 › 同步 › 扫码连接**；另一台电脑：**粘贴连接码**。OSS、Hub 地址和令牌、加密口令、大模型设置（含 API Key）一次填好。
连接码等同密码，只发给自己的设备。

### 4. 端到端加密

在 **设置 › 同步** 填一个加密口令（所有设备相同）。之后 OSS 和 Hub 上只有密文（AES-256-GCM，密钥由口令经 PBKDF2 派生），阿里云和 Hub 都看不到笔记内容。口令忘了，云端数据无法解密（各设备本机数据不受影响）。建议第一次设置同步时就设口令。

### 同步状态与冲突

- 顶栏的云图标：已同步 / 已存本机待同步（数字是待上传条数）/ 离线 / 出错；每条记录右侧的小云图标表示“只存在本机，还没上传”。
- 两台设备离线时修改**不同**记录：都保留。修改**同一条**记录的同一段文字：两个版本都保留，记录上出现分叉图标，点开可以比较、选一个或手动合并。所有历史版本都能找回（记录详情 › 历史版本）。

## 大模型

**设置 › 大模型** 里启用一家或几家，填 API Key；调用时按顺序尝试，失败自动换下一家。模型名常更新，每家都有“获取模型列表”按钮。

| 服务商 | 默认模型（可改） | 说明 |
|---|---|---|
| DeepSeek | `deepseek-flash` | 已关闭思考模式，总结更快 |
| 阿里云百炼（通义千问） | `qwen-plus` | 也可用业务空间专属地址；可选 qwen3.7-plus / max 等 |
| 智谱 GLM | `glm-4.7-flash` | 免费；旗舰 glm-5.3 |
| 月之暗面 Kimi | `kimi-k2.6` | 新模型 kimi-k3 |
| 火山方舟（豆包） | `doubao-seed-2-0-lite-260215` | 也可填接入点 ID |
| 百度千帆（文心） | `ernie-5.1` | |
| 腾讯混元（TokenHub） | `hy3` | |
| 讯飞星火 / 讯飞星辰 MaaS | `4.0Ultra` / 服务 ID | 星火用 APIPassword |
| MiniMax、硅基流动、OpenRouter | | |
| OpenAI、Anthropic Claude、Google Gemini、Mistral、xAI、Groq | | 国际服务 |
| Ollama、LM Studio | | 本机模型，数据不出电脑 |
| 自定义接口 ×3 | | 任何 OpenAI 兼容接口 |

用到大模型的地方：会议摘要（默认不发送“我的想法”）、检查类型（找出漏标的决定、行动、问题）、人物**会前简报**、项目进展摘要、收件箱整理建议、**把待问问题改写成英文问法**、对外纪要（中文 / 英文）、问笔记、本周回顾。每次发送前可以先看要发送的内容。

## 功能对照

**会议与速记**：一场会议一页（标题、时间、参会人、项目、主题框、按顺序的正文）；一页里的发言、想法、问题、决定、行动分别标记，可按主题框或按时间阅读；随手记不用先选会议或项目；未分类的进收件箱，事后补人物、项目、类型，原始记录时间不变。会议附件（白板、幻灯片照片）。

**分类与找回**：层级（研究方向 → 项目 → 子课题）、人物（@）、类型（想法 / 问题 / 决定 / 行动）三个维度分开；一条记录同时出现在人物页、项目页、问题区，任何一处修改都是同一条；关键词搜索 + 人物、项目（含下级）、日期、类型、只看未解决组合筛选，常用筛选存为视图；从任何地方都能回到原会议看上下文（自动定位到那一条）。

**从记下来到用得上**：问题 待问 → 已问待答 → 已解决，答案接在原问题下面并注明出自哪次会议；新建会议时带出相关未决问题；会议页显示“上次”会议和遗留事项；决定附理由，项目有决策日志；行动有负责人、截止日、完成状态；默认都是个人笔记，导出纪要时手动勾选可分享条目。

**双端与长期**：手机首页优先“继续当前会议、记想法、记问题”，长按图标有快捷方式；电脑有侧栏、快捷键、宽屏布局；离线可写、同步状态可见、冲突不覆盖；人物和课题可归档、改名、移动层级，关联不断；会议类型、人物角色、模板可自定义（博后时的“导师”，当研究员后加“学生”“学生指导”模板）。

## 数据与备份

- 数据位置：Windows `%APPDATA%\longjs\ResearchNote`（免安装版在 exe 旁的 `data`），安卓在应用私有目录。**设置 › 数据** 里可以看到。
- **导出 Markdown**：会议、人物、项目、随手记各一个文件，附件一起导出，任何编辑器都能打开。
- **完整备份**：全部改动历史 + 附件 + 当前数据（`data.json`），恢复时与现有数据合并、不覆盖。
- 设计上每个设备、OSS、Hub 都是完整副本；换存储桶或远端被清空时，各设备会自动把数据补回去。

## 快捷键（电脑）

`Ctrl+K` 搜索 · `Ctrl+N` 新会议 · `Ctrl+I` 记想法 · `Ctrl+Q` 记问题 · `Ctrl+J` 记一笔 · 会议速记框里 `回车` 保存、`Shift+回车` 换行

## 开发

```
app/              Flutter 应用（lib/core 数据层，lib/sync 同步引擎，lib/ai 大模型，lib/ui 界面）
packages/rn_sync/ 同步层（纯 Dart）
hub/              Hub 命令行
docs/DESIGN.md    数据模型与同步协议
```

本地测试（Flutter 3.50.1）：

```bash
(cd packages/rn_sync && dart test) && (cd hub && dart test) && (cd app && flutter analyze && flutter test)
```

CI（`.github/workflows/build.yml`）：先跑全部测试，再打安卓 APK、Windows 安装包 / 免安装版 / Hub，并对打包好的 Hub 和应用做冒烟测试，最后发布到 Releases。

### 安卓签名（建议设置一次）

在仓库 **Settings › Secrets and variables › Actions** 添加：`ANDROID_KEYSTORE_BASE64`（keystore 文件的 base64）、`ANDROID_KEY_PASSWORD`，以及 `ANDROID_KEY_ALIAS`（不填默认 `researchnote`）。可以直接复用 HydroSpeak 的那份 keystore（别名填 `hydrospeak`）。没设置时用调试签名，每次构建签名不同，升级要先卸载（数据可从 OSS / Hub 同步回来）。
