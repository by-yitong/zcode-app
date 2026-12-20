# ZCode Web Remote v4 API 协议规格

> 从 `https://zcode.z.ai/remote/v4/assets/index-BdDWMeL9.js` (4.5MB) 逆向提取
> 抓取日期: 2026-07-31
> 桌面端版本: app_version=3.5.3

## ★ 3.16+ 账号认证 (2026-10-20 逆向, 3.16.2 bundle)

桌面端 3.16 起 relay 强制账号认证, 旧免登录链路 (URL sid/hash → /ws HMAC) 对新桌面端失效。
app 已双模适配 (`RelayAuthMode.legacyHash | accountJwt`), 设计契约见 `design-3.16-account-auth.md`。

```
① OAuth:   GET https://chat.z.ai/api/oauth/authorize?client_id=client_P8X5CMWmlaRO9gyO-KSqtg
            &redirect_uri=https://zcode.z.ai/remote/v4&response_type=code&state=base64url({nonce})
            回调 /remote/v4?code&state → POST /api/v1/oauth/token {provider:"zai",code,redirect_uri,state}
            → {zcodeJwtToken, zaiAccessToken, userInfo}
② 设备:    GET /api/v1/remote/device (Bearer zcodeJwtToken) → {code:0,msg,data:[{device_sid,device_mid,online,meta}]}
③ 短时票:  POST /api/v1/remote/token {role:"terminal"} (Bearer JWT) → data:{token(22字符),expires_in}
④ WS:      wss://zcode.z.ai/api/v1/remote/ws2?token=<③>&mid=<mid>
            open 后 {"type":"auth_init","device_sid",...无role...} → auth_ack(matched)
            无 HMAC challenge; token 过期→重换③再重连
```

zcode_type 消息层 (bootstrap/bridge/rpc-frame) 与旧链路相同。REST 响应统一 `{code,msg,data}` 包装, code≠0 即失败。

**② `online` 字段 = 设备是否可选** (2026-12-02, 3.16.2 web bundle `index-*.js` 设备页实证):

- zod 契约 `{device_sid, device_mid?, online: boolean(必填), created_at, meta}`。
- web 设备页只把 `online:true` 的行当作可连接项 (`onlineConnections`), 按「在线 / 离线」两段展示
  (在线在前, 标题带数量), 离线行调暗、禁用、不可点; 回填上次设备也仅在它在线时生效。
- web 设备页在页面重新可见 / 网络恢复时重拉设备列表 (`subscribeVisible` → `refreshDevices`)。
- 列表按电脑合并: web 把同一 `device_mid` 的行归为一个条目 (`onlineConnections` = 其中在线的行)。
  同一台电脑每升级一次 ZCode 就多一条登记 (2026-12-02 真机: fedora 有 v4.1.2 在线、v3.17.2 离线两条,
  MID 相同), 不合并会显示成同名的多台。
- app 设备选择页同此规则: `DevicePickerScreen.groupDevices` 按 `device_mid` 合并, 条目在线 = 任一登记在线;
  可连的只有在线登记 (多个在线时先选连接); 离线条目调暗、不可选; 支持下拉刷新, App 回到前台时静默重拉。

**③ bootstrap 与「只开着草稿对话」的桌面端** (2026-12-02 真机日志, 桌面端 4.1.2, debug 构建):

- bootstrap-response 的 `result` (4.1.2 实测):
  `{desktopAppVersion, mobileTaskViewEpoch, windowControlSessionId, workspaces:[{kind, label, workspacePath, workspacePurpose}]}`
  — 工作区条目**不带** `workspaceIdentity` (本地工作区 identity == 路径)。
- `workspaces` 是桌面端当前开着的窗口。只开着一个草稿对话时, 里面只有一条
  `workspacePurpose:"conversation"` 的工作区 (`~/.zcode/workspace/draft-…`), **没有** project 工作区。
- 全局项目树 `window-project.readTree` 是 RPC, 必须先有桥; 桥挂在某个活跃工作区上, 但读的是全局树
  (实测: 在草稿工作区上开桥 → `bridge-ready` 181ms → RPC ready → readTree 返回
  `projects / deletedTasks / tasks / projectOrder`)。
- 网页端 (`/remote/v4/latest`) 同样依赖 bootstrap 选开桥的工作区: 一个工作区都没有时报 `workspace-closed`
  (「当前工作区已关闭 / 在桌面端重新打开目标工作区」); 只开草稿时在草稿工作区上开桥 (`startDraft`)。
- app: 以前项目列表为空就不开桥 → 读不到项目树 → 卡在「暂无可用工作区」。现在没有项目工作区时借草稿
  工作区开桥 (`Workspace.bridgeHostOf`), 读到项目树后再定入口; 一个项目都没有就进入该草稿对话。
- 配对成功后 host 会连推两条 `mobile-task-view-request` (`{epoch, zcode_type}`); 网页端同样不处理, 可忽略。

**④ sessions-index 订阅与 agent runtime** (2026-12-02 真机日志, 桌面端 4.1.2):

- `zcode-agent.subscribeSessionsIndexV4` 的 `runtimePolicy` 用 `existing-only` (app 与网页端一致): 只在该工作区的
  agent runtime **已在运行**时订阅, 不为了订阅列表去拉起 runtime。
- 工作区还没打开过对话时 runtime 没运行, host 回 `ERROR: ZCode Agent runtime is not running.` — 这是预期响应,
  不是故障。打开对话 (`subscribeConversationV4`) 时 host 才拉起 runtime (ack 里
  `cliProcessState: "spawned"`), 之后同一工作区的 sessions-index 就能订上。
- 网页端把它当可恢复状态: 监听 `onAgentRuntimeRestarted` 后重新订阅。
- app: `RelayClient.onConversationSubscribed` (会话订阅成功时发出) 触发 `sessionsIndexSyncProvider` 补订;
  runtime 未运行时不再当成订阅失败告警。实测: 切到 GoStudio → 「runtime 未运行, 打开对话后再订阅」→
  打开一个对话 → 「已订阅: GoStudio, 快照 42 会话」。
- `window-project` channel 在桌面端 4.1.2 上不可用: `window-project.readTree` 不立即报错, 而是 host 等满自己的
  channel 超时后回 `Channel name 'window-project' timed out after 1000ms`; `project.readTree` 可用, 返回相同的项目树。
  app 用 `ReadTreeChannel` 记住可用的 channel (首次回退后直接走 `project`), 不再每次开桥都白等这 1 秒
  (实测: 冷启动首次 readTree 仍回退一次, 之后开桥直接 `project.readTree`)。

**网页端登录页** (2026-12-02 实测 `zcode.z.ai/remote/v4/latest`, 未登录状态下打开带 `sid/mid` 的链接):

- 登录卡: 品牌标 + `ZCode` + 标题「登录后继续使用 Web 远程控制」, 说明「请选择与电脑端相同的
  登录平台，并使用同一账号。」, 区域切换「中国 | 全球」(默认中国), 以及单个按钮
  「通过浏览器授权登录」(跳系统浏览器授权; app 内仍是 WebView)。
- 区域即登录平台: 中国 = bigmodel (bigmodel.cn), 全球 = zai (chat.z.ai)。
- 不带参数打开 `/remote/v4` 只会显示「手机连接已失效」— relay 参数由桌面端二维码链接给出。
- app 登录页 (`LoginScreen`) 沿用同样的内容与顺序 (品牌标 + 产品名 / 标题、说明、区域切换、主按钮),
  但不套卡片 (按用户要求直接排在页面背景上); 选好区域后跳 `/account-login?provider=zai|bigmodel`
  直接开始授权, 不再经过登录平台选择页。

---

## ★ v3 → v4 核心变化

| v3 | v4 | 说明 |
|----|-----|------|
| `zcode-task.enqueueTaskCommand` | `zcode-agent.sendConversationCommandV4` | 发消息 |
| `zcode-task.getTaskSnapshotWithEtag` | `zcode-task.getTaskSnapshotWithEtag` (不变) | 历史快照 (channel 不变) |
| `zcode-task.respondPermission` | `zcode-agent.sendConversationCommandV4(resolveInteraction)` | 权限回应 (合入 command) |
| `zcode-session.onDynamicSessionEvent` | `zcode-agent.onDynamicConversationFrame` | 流式事件订阅 |
| `zcode-session.createSession` | `zcode-agent.sendConversationCommandV4(createSession)` | 创建会话 (合入 command) |
| `zcode-session.setModel` | `zcode-agent.sendConversationCommandV4(switchModelConfig)` | 热切换模型 (合入 command) |
| `zcode-session.setThoughtLevel` | `zcode-agent.sendConversationCommandV4(switchModelConfig)` | 思考级别 (合入 model 切换) |
| `zcode-session.setMode` | `zcode-agent.sendConversationCommandV4(switchCollaborationMode)` | 代理模式 (合入 command) |
| `zcode-session.compact` | `zcode-agent.sendConversationCommandV4(compact)` | 压缩对话 (合入 command) |
| `zcode-session.stop` | `zcode-agent.sendConversationCommandV4(stop)` | 停止生成 (合入 command) |
| `zcode-session.rewind` | `zcode-agent.sendConversationCommandV4(applyFileRewind)` | 回退 (合入 command) |

**核心架构变化**: v4 把几乎所有会话操作统一为 `sendConversationCommandV4`，通过 `envelope.kind` 区分命令类型。只有 `subscribeConversationV4` (订阅事件流) 和 `getTaskSnapshotWithEtag` (快照) 是独立方法。

**Channel 变化**: 整个对话协议从 `zcode-task`/`zcode-session` 迁移到 **`zcode-agent`** channel。
**注意**: `getTaskSnapshotWithEtag` 仍在 **`zcode-task`** channel 上。
⚠️ 2026-08-16 网页端实测: 网页加载历史**不走** `getTaskSnapshotWithEtag` (它走 session 冷恢复,
需要 provider registry 就绪, 桌面端刚重启/会话空闲时会报「当前没有可用的模型供应商和模型」)。
网页主路径 = `subscribeConversationV4` (尾部窗口) + `conversationRowsRangeV4` (行日志直读+分页)。
app 已切换到同一模式, getTaskSnapshotWithEtag 仅作 legacy 会话兜底。

## v4 连接握手 (3步)

```
1. helloConversationV4() → 服务器返回 {kind:"hello", protocolVersion:3, connectionId, clientMode, deliveryProfile, serverTime, capabilities, auth}
2. initializeConversationV4({kind:"clientHello", protocolVersion:3, clientId, appVersion}) → 初始化
3. subscribeConversationV4({workspacePath, sessionId, base?, visibility?}) → 订阅会话事件流
```

### clientHello 参数
```typescript
{
  kind: "clientHello",
  protocolVersion: 3,
  clientId: string,       // 客户端生成的唯一ID
  clientKind?: "desktop" | "web" | "mobileRemote" | "mobileApp",
  appVersion: string
}
```

### hello 响应
```typescript
{
  kind: "hello",
  protocolVersion: 3,
  connectionId: string,
  clientMode: "desktop-continuous" | "web-remote-replayable",
  deliveryProfile: "continuous" | "replayable",
  serverTime: number,  // timestamp
  capabilities: object,
  auth: { userId?: string }
}
```

## ★ 核心 V4 方法 (全部在 zcode-agent channel)

### 订阅/取消订阅

#### subscribeConversationV4
订阅单个会话的事件流 (消息流、状态更新等)。
```typescript
channel: "zcode-agent"
method: "subscribeConversationV4"
args: [{
  workspacePath: string,
  workspaceIdentity?: string,
  sessionId: string,
  base?: { logEpoch: string, seq: number },  // 断线重连时传入
  visibility?: "foreground" | "background"
}]
→ ack: { subscriptionId: string, mode: "snapshot" | "resume", logEpoch: string }
```

#### unsubscribeConversationV4
```typescript
args: [{ workspacePath, workspaceIdentity?, subscriptionId }]
```

#### resyncConversationV4
强制重新同步 (bridge 重连后用)。
```typescript
args: [{
  workspacePath, workspaceIdentity?,
  subscriptionId,
  base?: { logEpoch, seq },
  forceSnapshot?: boolean
}]
```

#### subscribeSessionsIndexV4
订阅工作区会话列表变更 (2026-08-16 网页端抓包实测)。
```typescript
args: [{
  workspacePath, workspaceIdentity?,
  runtimePolicy?: "existing-only"   // 网页端用 existing-only, agent 未运行时不拉起
}]
→ { ack: { subscriptionId: "six-...", mode: "snapshot", logEpoch } }
```
帧 (onDynamicConversationFrame 同机制, topic 不同):
```typescript
topic: "sessions-index/<workspaceIdentity>"
payload.kind == "snapshot" → { snapshot: { workspaceId, logEpoch, sessions: [{
  sessionId, workspaceId, title, titleSource,
  phase: "running"|"completedSuccess"|...,
  sessionEnded, hasBackgroundWork,
  lastActivityAt, lastAssistantPreview,   // 列表预览文本
  lastTerminalQuery: { queryId, historyRoundCount },
  createdAt
}] } }
payload.kind == "deltas" → { deltas: [
  { op: "session.upserted", session: {...同上} },
  { op: "session.removed", sessionId }
] }
```

#### subscribeWorkspaceConfigV4
订阅工作区配置变更 (模型选项、slash commands 等)。
(同上参数结构)

### 发送命令

#### sendConversationCommandV4 ★★★
**v4 核心方法** — 替代了 v3 的 enqueueTaskCommand + respondPermission + createSession + setModel 等。

```typescript
channel: "zcode-agent"
method: "sendConversationCommandV4"
args: [{
  workspacePath: string,
  workspaceIdentity?: string,
  envelope: CommandEnvelope  // 见下文
}]
→ { commandId: string, status: "accepted"|"rejected"|"stale"|"duplicate"|"noop"|"failed", ... }
```

##### CommandEnvelope 结构
```typescript
{
  sourceCommandId: string,   // UUID
  queueItemId: string,       // UUID
  clientId: string,          // 客户端ID
  kind: "sendText" | "sendGoalCommand" | "compact",
  text: string,              // 用户输入文本
  attachments: Attachment[], // 附件数组
  delivery: {
    requested: "auto" | "startNow" | "queue" | "guide",
    admitted: "startNow" | "queue" | "guide",
    fallbackReasonCode?: string
  },
  order: {
    admissionSeq: number,
    queuePosition?: number
  },
  steer?: {
    state: "notRequested" | "submitting" | "steering" | "guided" | "fellBack",
    reasonCode?: string
  },
  dispatch?: {
    state: "admitted" | "queued" | "reserved" | "promoting" | "drained",
    reservationId?: string
  }
}
```

**注意**: envelope 是通用容器，但实际发送时很多字段由服务器填充。客户端主要提供 `kind`, `text`, `attachments`。

##### 所有命令类型 (通过 sendConversationCommandV4)

| 命令类型 | 参数 | 说明 |
|---------|------|------|
| `createSession` | `{workspaceId, firstInput?:{text,attachments}, config?, runtimeModel?, mcpServers?}` | 创建新会话 |
| `createSelectionSideSession` | `{}` | 创建侧边选择会话 |
| `sendText` | `{text, attachments?, heldQueueDisposition?, expectedHeldQueueItemIds?, automationId?, toolDisallowlist?}` | 发送文本消息 |
| `sendGoalCommand` | `{text, displayText?, heldQueueDisposition?, ...}` | 发送 Goal 命令 |
| `stop` | `{expectedForegroundExecutionId?}` | 停止生成 |
| `compact` | `{}` | 压缩对话 |
| `forkAssistant` | `{target}` | 分叉助手 |
| `applyFileRewind` | `{target}` | 回退文件变更 |
| `editUserQuery` | `{target, newText, attachments?, workspaceMode?}` | 编辑用户消息 |
| `retryTurn` | `{target}` | 重试轮次 |
| `setAssistantFeedback` | `{target, feedback: "like"\|"dislike"\|null}` | 赞/踩 |
| `sendQueuedNow` | `{queueItemId}` | 立即发送排队项 |
| `editQueueItem` | `{queueItemId, newText}` | 编辑排队项 |
| `reorderQueueItem` | `{queueItemId, beforeQueueItemId}` | 重排队列 |
| `deleteQueueItem` | `{queueItemId}` | 删除排队项 |
| `setAutoDrain` | `{autoDrain: boolean}` | 自动排空队列 |
| **resolveInteraction** ★ | `{interactionId, answer:{optionId?, freeText?, action?, content?}}` | **权限回应** (替代 respondPermission) |
| `snoozeInteractionAutoResolution` | `{interactionId}` | 延迟交互自动解决 |
| **switchModelConfig** ★ | `{provider, model, thought, runtimeModel?}` | **切换模型+思考级别** |
| **switchCollaborationMode** ★ | `{mode: "build"\|"edit"\|"plan"\|"yolo"}` | **切换代理模式** |
| `setFollowupMode` | `{mode: "queue"\|"guide"}` | 设置追问模式 |
| `pauseGoal` | `{}` | 暂停 Goal |
| `resumeGoal` | `{}` | 恢复 Goal |
| `cancelBackgroundWork` | `{workId}` | 取消后台工作 |
| `renameSession` | `{title}` | 重命名会话 |
| `deleteSession` | `{}` | 删除会话 |

**注意**: v4 的 `switchCollaborationMode` 只有 4 种 mode: `build|edit|plan|yolo` (没有 v3 的 `auto`)。

### 权限交互 (resolveInteraction)

v4 的权限回应通过 `sendConversationCommandV4(resolveInteraction)` 实现：

```typescript
envelope: {
  ...commandBase,
  kind: 不走 envelope.kind 路径,
  // 实际是通过 command type "resolveInteraction":
}
// sendConversationCommandV4 的 envelope 结构:
{
  sourceCommandId, queueItemId, clientId,
  // command payload:
  resolveInteraction: {
    interactionId: string,
    answer: {
      optionId?: string,        // 选中的 option ID
      freeText?: string,        // 自由文本回答
      action?: "accept" | "decline" | "cancel",
      content?: string | object // 附加内容
    }
  }
}
```

**权限选项 kind**: `allowOnce | allowAlways | deny | custom`
- `allowOnce` → 允许一次

**★ AskUserQuestion (kind="userInput" 带 questions[]) 的回答** (3.12.3 renderer 逆向,
Vat() 逐字对齐 — 网页端弹窗逐题作答后**一次性** resolveInteraction, 不发用户消息):
- 提交: `answer: {action: "accept", content: {...}}`, 每题
  `vals = [...选中选项的 value (非 label), ...(自定义文本 trim 非空 ? [文本] : [])]`,
  vals 为空的题整题跳过:
  ```typescript
  content = {
    answers: { [question 原文]: vals.join(", ") },  // 所有有值的题
    answer_0: q0.multiSelect ? vals : vals[0],      // 每题按下标
    answer_1: ...,
    answer: content.answer_0,  // 仅单题且 answer_0 存在时
  }
  ```
- 忽略: `answer: {action: "decline"}` (无 content)
- `allowAlways` → 始终允许
- `deny` → 拒绝
- `custom` → 自定义

### 查询/分页

#### queryConversationCommandsV4
查询命令状态。
```typescript
args: [{ workspacePath, workspaceIdentity?, commands: [{sessionId, commandId}[]] }]
→ { results: [{key, result: {commandId, status, reasonCode?, result?}}] }
```

#### conversationRowsRangeV4
分页加载历史消息 (rows)。**★ 2026-08-16 网页端实测: 网页加载历史会话的主路径就是它
(不是 getTaskSnapshotWithEtag)** — 纯行日志读取, 不触发会话冷恢复、不依赖 provider
registry 就绪; 首屏 limit=200, 上滑翻页 limit=60~100 逐段向前。
```typescript
args: [{
  workspacePath, workspaceIdentity?,
  sessionId,
  beforeRowId?: number,  // 向上翻页 (取该 rowId 之前的更早行); 空 = 尾部
  limit: number
}]
→ {
  rows: [...],            // rowId 升序的行数组
  atSeq: number,          // 读取时水位
  atLogEpoch: string,     // 陈旧读防护: ≠ 当前 epoch 时整批丢弃
  hasMore: boolean        // beforeRowId 方向是否还有更早行
}
```
行 kind: turnHeader (回合头, 含 state/activeMs/fileChanges) / userInput /
assistantText / reasoning / toolCall / subagent / timelineMarker。
注意 workspaceIdentity 必传 (远程工作区缺它 → 按 path 解析 → 「没有可用的模型供应商」类错误)。

#### conversationPlansV4
获取会话计划。
```typescript
args: [{ workspacePath, workspaceIdentity?, sessionId }]
→ { plans: [...], atSeq, atLogEpoch }
```

#### conversationFileChangesV4
获取某轮文件变更详情 (清单 + diff patches)。官方开源 zcode-protocol-v4
transport schema 实证 (2026-12-11): target = 该轮 turnHeader 行的
{rowId, entityId}; 之前 App 漏传 target 且 UI 从未调用, 变更摘要只能
靠工具活动刮路径, bash 改的文件点开是空的。
```typescript
args: [{
  workspacePath, workspaceIdentity?,
  sessionId,
  target: { rowId: number, entityId: string },
  baseRevision, baseLogEpoch
}]
→ {
  files, additions, deletions, state?: "active"|"reverted",
  items: [{ path, additions, deletions, discontinuous?,
            writeCount, toolNames: string[],
            patches: [{ oldStart, oldLines, newStart, newLines,
                        lines: string[] }] }]
}
```

#### conversationFileRewindPreviewV4
预览文件回退。
```typescript
args: [{ workspacePath, workspaceIdentity?, sessionId, target, baseRevision, baseLogEpoch }]
```

#### getTaskSnapshotWithEtag
获取快照 (支持 etag 缓存)。
```typescript
channel: "zcode-task"  // 注意: 仍在 zcode-task channel!
method: "getTaskSnapshotWithEtag"
args: [{ workspacePath, workspaceIdentity?, taskId, ifNoneMatch?: string }]
→ { snapshot: ConversationSnapshot, etag: string }
或 { notModified: true } (etag 未变时)
```

### 附件上传 (V4 Attachment)

4步上传流程 (3.14.3 asar 逆向核实, 与 App relay_client.uploadAttachmentV4 同款):

```typescript
// 1. 开始上传 — uploadId = "upload-<uuid>" (客户端生成);
//    checksum = "sha256:<全文件 SHA-256 hex 小写>" — 必须带 sha256: 前缀
//    (服务端 zod 严格校验 /^sha256:[0-9a-f]{64}$/, 裸 hex 直接拒);
//    totalChunks = ceil(totalBytes / 393216)  // 分片固定 384*1024
attachmentBeginV4({ workspacePath, workspaceIdentity?, sessionId, uploadId, fileName, mime, totalBytes, totalChunks, checksum })
→ { state: "awaitingChunks"|"committed", nextChunkIndex?, ref? }
//    state=committed: checksum 去重命中, 直接用返回的 ref, 跳过 2/3 步;
//    否则从 nextChunkIndex 起续传 (通常 0)

// 2. 上传分块 — 字段名是 dataBase64 (非 data); 无逐块 checksum
attachmentChunkV4({ workspacePath, workspaceIdentity?, sessionId, uploadId, chunkIndex, dataBase64: base64 })
→ { nextChunkIndex: number }  // 必须 == chunkIndex+1, 否则进度异常

// 3. 提交
attachmentCommitV4({ workspacePath, workspaceIdentity?, sessionId, uploadId })
→ { ref: string }

// 4. 失败清理 (abort 错误可静默吞)
attachmentAbortV4({ workspacePath, workspaceIdentity?, sessionId, uploadId })
```

发送: `sendText` payload 带 `attachments: [{ref, fileName, mime, bytes}]`(strict schema, 恰好四字段; text 可空串)。
回显: userInput 行自带 `attachments: [{ref, fileName, mime, bytes, previewRef?}]`。
服务端限额: maxStaged 64MB, 未提交上传 TTL 5min, 未引用产物 TTL 24h。

### 附件读取

```typescript
attachmentReadV4({ workspacePath, workspaceIdentity?, sessionId, ref, offset, limit })
→ { bytes: base64, nextOffset?: number, mediaType?: string }
// 循环读: offset 从 0 起, 每次推进 nextOffset, 直到无 nextOffset;
// 分段 base64 长度恒为 4 的倍数, 可直接字符串拼接后一次解码
```

### 运行时模型解析

```typescript
resolveRuntimeModelForV4({
  workspacePath, workspaceIdentity?,
  sessionId?,
  model: "provider/model",
  thoughtLevel?: string,
  modelProviderFamilySelectedKeys?: string[]
})
```

### 事件监听

#### onDynamicConversationFrame ★★★
订阅对话帧事件 (流式消息、状态更新等)。这是 v4 的核心事件流。

```typescript
channel: "zcode-agent"
method: "onDynamicConversationFrame"  // listen (type=102)
args: [workspacePath, workspaceIdentity?]
→ Stream<Frame>
```

#### onDynamicConversationTelemetryFact
遥测事件。
```typescript
method: "onDynamicConversationTelemetryFact"  // listen
```

#### onAgentRuntimeRestarted
Agent 运行时重启通知。
```typescript
method: "onAgentRuntimeRestarted"  // listen
→ { workspaceKey }
```

## ★ V4 Frame (事件帧) 结构

### Frame 顶层结构
```typescript
{
  topic: string,            // "conversation/{sessionId}" | "sessions-index/{id}" | "workspace-config/{id}"
  subscriptionId: string,
  fromSeq: number,
  toSeq: number,
  sentAt: number,           // timestamp
  payload: SnapshotPayload | DeltaPayload
}
```

### payload 类型 1: snapshot (完整快照)
```typescript
{
  kind: "snapshot",
  snapshot: ConversationSnapshot  // 见下文
}
```

### payload 类型 2: deltas (增量更新)
```typescript
{
  kind: "deltas",
  deltas: Delta[]  // 见下文
}
```

## ★ ConversationSnapshot 结构

```typescript
{
  protocolVersion: 1,
  sessionId: string,
  logEpoch: string,
  seq: number,
  revision: number,
  
  control: {
    phase: "draft" | "prewarming" | "running" | "completedSuccess" | "completedInterrupted" | "error",
    sessionEnded: boolean,
    canStop: boolean,
    stopState: "idle" | "stoppable" | "stopping",
    stopTargetKind: "assistant" | "tool" | "subagent" | "compact" | "goalVerifier" | "goalContinuation" | "turnSteer" | "mixed" | "unknown",
    activeWorks: BackgroundWork[],
    lastError: { message, name, stack? } | null,
    apiRetry: { ... } | null
  },
  
  availability: {
    fork: { allowed: boolean, reasonCode?: string },
    compact: { allowed: boolean, reasonCode?: string },
    switchModelConfig: { allowed: boolean, reasonCode?: string },
    setFollowupMode: { allowed: boolean, reasonCode?: string },
    queueEdit: { allowed: boolean, reasonCode?: string },
    sendQueuedNow: { allowed: boolean, reasonCode?: string },
    pauseGoal: { allowed: boolean, reasonCode?: string },
    resumeGoal: { allowed: boolean, reasonCode?: string }
  },
  
  inputRouting: {
    mode: "startNow" | "enqueue" | "guide" | "reject" | "choice",
    reasonCode?: string
  },
  
  meta: {
    title: string,
    titleSource: "default" | "generated" | "custom"
  },
  
  config: {
    provider: string,
    model: string,
    thought: string,                        // "max" | "medium" | "nothink"
    thoughtLevels: string[],                // 可用的思考级别
    followupMode: "queue" | "guide",
    mode: string                            // "build" | "edit" | "plan" | "yolo"
  },
  
  usage: {
    contextWindow: {
      usedTokens: number,
      maxTokens: number,
      autoCompactThresholdTokens: number | null,
      cache?: object,
      breakdown?: object
    } | null,
    cumulative: {
      inputTokens: number,
      outputTokens: number,
      ...
    }
  },
  
  queue: {
    items: Envelope[],
    autoDrain: boolean,
    pauseReason?: "stopped" | "manual"
  },
  
  pendingInteractions: PendingInteraction[],   // 权限/用户输入请求
  pendingCommands: PendingCommand[],
  backgroundWorks: BackgroundWork[],
  subagents?: {
    revision: number,
    childSessionIds: string[],
    running: object[],
    endedTotal: number
  },
  workflowRuns?: {                 // 2026-12-20 对齐 iOS 社区版
    revision: number,
    runs: WorkflowRun[]            // { runId, label/title, status, currentPhase, phaseNames,
                                   //   phases, nodes, actors, usage, error/failureMessage, resultPreview }
  },
  
  goal: {
    targetId: string,
    objective: string,
    summaryTitle: string | null,
    timeUsedSeconds: number,
    activeRunStartedAtMs: number | null,
    status: "active" | "paused" | "verifying" | "verified" | "notSatisfied" | "failed",
    iteration: number
  } | null,
  
  plan: {
    items: [{
      id: string,
      content: string,
      status: "pending" | "inProgress" | "completed"
    }],
    updatedAt: number
  } | null,
  
  rows: {
    window: Row[],          // 消息行数组
    totalCount: number,
    firstRowId: number | null
  }
}
```

## ★ Row (消息行) 类型

Row 是 v4 的核心显示单元，替代了 v3 的 `messages[]`。每行有 `kind` 字段区分类型。

所有 Row 类型共享基础字段 (VE):
```typescript
{
  rowId: number,
  turnId: string,
  revision: number,
  // ... 其他公共字段
}
```

### Row 类型列表

| kind | 说明 | 特有字段 |
|------|------|---------|
| `turnHeader` | 轮次标题 | origin, executionKind, state, startedAt, endedAt?, activeMs?, workSegments?, fileChanges? ★ |
| `userInput` | 用户消息 | text, origin, originMeta |
| `assistantText` | AI 正文 | text, state, model, feedback |
| `reasoning` | AI 思考 | text, state, durationMs |
| `toolCall` | 工具调用 | toolCallId, toolName, status, inputText, input, output, error |
| `subagent` | 子代理 | parentToolCallId, subagentType, status, summaryText, childSessionId |
| `timelineMarker` | 时间线标记 | sourceCommandId, lane, marker |

> ★ turnHeader 完整字段 (桌面端 3.7.7 asar Zod schema 逆向确认, 2026-08-16):
> ```typescript
> {
>   kind: "turnHeader", rowId, turnId, revision,
>   createdAt, createdAtSeq,
>   origin: "userInput" | "backgroundResult" | "goalContinuation" | "editRerun",
>   executionKind?: "agent" | "controlOnly",
>   sourceCommandId?: string,
>   historyRoundCount?: number,
>   state: "running" | "completedSuccess" | "completedInterrupted" | "failed",
>   startedAt: number,                    // 轮次开始 (必有)
>   endedAt?: number,                     // 轮次结束 (完成后)
>   activeMs?: number,                    // 服务器算好的活跃时长 (最优先)
>   workSegments?: [{segmentId, triggerEntityId?, startedAt, endedAt?, activeMs?}],
>   fileChanges?: { additions: number, deletions: number, files: number,
>                   state?: "active" | "reverted" },
> }
> ```
> **"已工作 X 分 Y 秒"的数据源**就是 turnHeader (桌面端 hyt/byt 函数):
> activeMs 优先 → endedAt−startedAt → 运行中 now−startedAt 实时跳动。
> 格式化 (Nvt): 秒取整最少 1s, 天/时/分/秒最多两个单位。
> **"N 个文件已更改 +N −M"** 用 fileChanges, 不必从工具 result 里刮。

### Row 详细结构

#### userInput
```typescript
{
  kind: "userInput",
  rowId, turnId, revision,
  text: string,
  origin: "realUser" | "backgroundResult" | "goalContinuation" | "mailbox" | "synthetic",
  originMeta?: { backgroundSource?: "bash"|"subagent", workId?: string },
  backgroundSource?: string,
  workId?: string
}
```

#### assistantText ★
```typescript
{
  kind: "assistantText",
  rowId, turnId, revision,
  text: string,                       // 正文内容 (流式追加)
  state: "streaming" | "complete" | "interrupted" | "failed",
  model?: string,
  feedback?: "like" | "dislike"
}
```

#### reasoning
```typescript
{
  kind: "reasoning",
  rowId, turnId, revision,
  text: string,                       // 思考内容 (流式追加)
  state: "streaming" | "complete" | "interrupted",
  durationMs?: number
}
```

#### toolCall ★
```typescript
{
  kind: "toolCall",
  rowId, turnId, revision,
  toolCallId: string,
  toolName: string,
  status: "inputStreaming" | "pendingApproval" | "running" | "success" | "error" | "cancelled",
  inputText: string,                  // 工具输入参数 (流式追加)
  input?: object,                     // 解析后的输入
  output?: {
    text: string,                     // 输出文本
    truncated?: { totalBytes, ref }   // 截断信息
  },
  error?: { message, name, stack? }
}
```

**★ toolCall.status = "pendingApproval" 就是权限请求！**
不需要单独的 permission 事件，权限请求是 toolCall 的一个状态。

### 子代理行
```typescript
{
  kind: "subagent",
  rowId, turnId, revision,
  parentToolCallId?: string,
  subagentType: string,
  status: "running" | "success" | "failed" | "cancelled",
  summaryText: string,
  childSessionId?: string,
  backgrounded?: boolean
}
```

## ★ Delta 操作类型

帧的 `payload.deltas[]` 数组中每个 delta 是以下之一:

```typescript
// 1. 追加新行
{ op: "row.appended", row: Row }

// 2. 更新已有行 (替换)
{ op: "row.upserted", row: Row }

// 3. 删除行
{ op: "row.removed", fromRowId: number }

// 4. 行增量 (流式追加文本) ★
{ op: "row.delta", rowId: number, path: DeltaPath, append: string }

// 5. 状态更新 (patch)
{ op: "state.updated", patch: Partial<ConversationSnapshot> }

// 6. 工作流运行增量 (2026-12-20 对齐 iOS 社区版)
//    握手 capabilities 需带 workflowRunDeltas: true
{ op: "workflowRun.updated", revision: number, runId: string, run?: WorkflowRun, nodes?: object[], actors?: object[], removedNodes?: object[], removedActors?: object[], cleared?: string[] }
{ op: "workflowRun.removed", revision: number, runId: string }
```

`workflowRun.updated` 按 `revision` 只前进不后退; `nodes`/`actors` 以
`(siteId, ordinal)` 为键合并, `removedNodes`/`removedActors` 按键删除。
`state.updated.patch.workflowRuns` 则是权威全量替换。工作流内子代理以
`actors[].sessionId` 归属工作流, 不应在独立活跃子智能体列表中重复计数。

### DeltaPath (row.delta 的 path 字段)

`row.delta` 的 `path` 指定追加文本到哪个字段:

| path | 说明 | 适用 Row kind |
|------|------|--------------|
| `text` | 正文/文本追加 | assistantText, reasoning |
| `inputText` | 工具输入追加 | toolCall |
| `output.text` | 工具输出追加 | toolCall |
| `summaryText` | 摘要追加 | subagent |

**流式渲染**: 收到 `row.delta` 时，找到 `rowId` 对应的行，把 `append` 文本追加到 `path` 指定的字段。

## ★ PendingInteraction (权限/用户输入请求)

```typescript
{
  interactionId: string,
  kind: "permission" | "userInput",
  anchorRowId: number | null,
  createdAt: number,
  autoResolution?: { state: "snoozed", snoozedAt: number, startedAt: number, deadlineAt: number },
  
  // kind="permission" 时:
  payload?: {
    kind: "permission",
    toolCallId: string,
    toolName: string,
    summary: string,
    detail: object,
    origin?: string,
    options: [{
      optionId: string,
      label: string,
      kind: "allowOnce" | "allowAlways" | "deny" | "custom",
      response?: object
    }]
  },
  
  // kind="userInput" 时:
  payload?: {
    kind: "userInput",
    prompt: string,
    freeText: boolean,
    options?: [{ optionId: string, label: string }],
    sensitive?: boolean,
    toolName?: string,
    toolCallId?: string,
    traceId?: string,
    input?: object,
    schema?: object,
    questions?: [{
      question: string,
      header: string,
      options: [{ value: string, label: string, description?: string, preview?: string }],
      multiSelect?: boolean
    }],
    currentQuestionIndex?: number,
    answerDrafts?: object,
    origin?: string
  }
}
```

**★ v4 权限与 v3 的区别**:
- v3: `permission.requested` 独立事件 + `respondPermission` RPC
- v4: 权限请求在 `snapshot.pendingInteractions[]` 中，回应通过 `sendConversationCommandV4(resolveInteraction)`
- v4 的权限选项 kind: `allowOnce | allowAlways | deny | custom` (v3 是 `allow_once | allow_always | deny`)

## ★ Sessions-Index Snapshot (会话列表)

```typescript
{
  protocolVersion: 1,
  workspaceId: string,
  logEpoch: string,
  sessions: [{
    sessionId: string,
    workspaceId: string,
    parentSessionId?: string,
    title: string,
    titleSource: "default" | "generated" | "custom",
    phase: "draft" | "prewarming" | "running" | "completedSuccess" | "completedInterrupted" | "error",
    sessionEnded: boolean,
    hasBackgroundWork: boolean,
    pendingInteraction?: { interactionId, kind, toolName?, autoResolution? },
    pendingInteractionSummary?: { ... },
    goalStatus?: "active" | "paused" | "verifying" | "verified" | "notSatisfied" | "failed",
    lastActivityAt: number,
    lastAssistantPreview?: string,
    createdAt: number
  }]
}
```

Sessions-Index Delta:
```typescript
{ op: "session.upserted", session: Session }
{ op: "session.removed", sessionId: string }
```

## ★ Workspace-Config Snapshot

```typescript
{
  protocolVersion: 1,
  workspaceId: string,
  logEpoch: string,
  config: {
    configOptions: [{
      id: string,
      name: string,
      description?: string,
      category?: string,
      type: "select" | "boolean",
      currentValue?: string,
      ...
    }],
    slashCommands: [{
      ...
    }]
  }
}
```

Workspace-Config Delta:
```typescript
{ op: "config.updated", config: Config }
```

## 其他 Channel 方法 (非 V4)

### zcode-task channel (任务管理)
| 方法 | 参数 | 说明 |
|------|------|------|
| `listTaskList` | `{workspaceScopes, kind?, limit?, search?, sortBy?}` | 列出任务 |
| `listPinnedTasks` | `{workspacePath, workspaceIdentity?}` | 置顶任务 |
| `listGroupedTaskViewStructure` | `{workspaceScopes}` | 分组视图 |
| `createTask` | `{workspacePath, workspaceIdentity?, provider, mcpServers}` | 创建任务 |
| `deleteTask` | `{workspacePath, taskId, workspaceIdentity?}` | 删除任务 |
| `archiveTask` | `{workspacePath, taskId, workspaceIdentity?}` | 归档任务 |
| `unarchiveTask` | `{workspacePath, taskId, workspaceIdentity?}` | 取消归档 |
| `renameTask` | `{workspacePath, taskId, title, workspaceIdentity?}` | 重命名 |
| `setTaskPinned` | `{workspacePath, taskId, pinned, workspaceIdentity?}` | 设置置顶 |
| `setTaskUnread` | `{workspacePath, taskId, unread, workspaceIdentity?}` | 设置未读 |
| `createTaskGroup` | `{workspaceScopes, ...}` | 创建分组 |
| `deleteTaskGroup` | `{groupId, workspaceScopes}` | 删除分组 |
| `renameTaskGroup` | `{groupId, title, workspaceScopes}` | 重命名分组 |
| `updateTaskGroupColor` | `{groupId, ..., workspaceScopes}` | 更新颜色 |
| `applyGroupedTaskViewOrder` | `{workspaceScopes, ...}` | 排序 |
| `onDynamicWorkspaceEvent` | `{workspacePath, workspaceIdentity?}` | 工作区事件 (listen) |
| `restartWorkspaceProcess` | `{workspacePath, provider, resumeTaskId?, bumpRuntimeEpoch?, workspaceIdentity?}` | 重启工作区进程 |
| `releaseWorkspacePreparation` | `{workspacePath, provider, workspaceIdentity?}` | 释放预热 |
| `setWorkspacePreferredModel` | `{workspacePath, provider, modelId, modelRef, workspaceIdentity?}` | 工作区首选模型 |

### zcode-session channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `createSession` | `{workspacePath, mode, model?, persistence?, workspaceIdentity?}` | 创建会话 (旧接口,仍可用) |
| `readSession` | `{workspacePath, sessionId, messageLimit?, workspaceIdentity?}` | 读取会话 |
| `readWorkspaceState` | `{workspacePath, workspaceIdentity?}` | 工作区状态 |
| `closeSession` | `{workspacePath, sessionId, workspaceIdentity?}` | 关闭会话 |
| `setModel` | `{workspacePath, sessionId, model, workspaceIdentity?}` | 设置模型 (旧接口) |
| `setThoughtLevel` | `{workspacePath, sessionId, thoughtLevel, workspaceIdentity?}` | 思考级别 (旧接口) |
| `setWorkspaceDefaultModel` | `{workspacePath, model, workspaceIdentity?}` | 工作区默认模型 |
| `setWorkspaceDefaultThoughtLevel` | `{workspacePath, thoughtLevel, workspaceIdentity?}` | 工作区默认思考 |
| `respondProviderRuntimeHeaders` | `{workspacePath, sessionId, requestId, response?, runtimeProviderHeaders?, errorMessage?, workspaceIdentity?}` | Provider runtime headers |
| `onDynamicProviderRuntimeHeadersRequest` | `{workspacePath, sessionId, workspaceIdentity?}` | (listen) |
| `getWorkspaceRuntimeIdentity` | `{workspacePath, workspaceIdentity?}` | 运行时身份 |

### zcode-agent channel (V4 对话 + 插件)
| 方法 | 参数 | 说明 |
|------|------|------|
| 所有 V4 方法 (见上文) | — | 对话核心 |
| `getPluginsOverview` | `{workspacePath}` | 插件概览 |
| `listPlugins` | `{workspacePath}` | 插件列表 |
| `installPlugin` | `{marketplace, pluginName, operationId, scope}` | 安装插件 |
| `uninstallPlugin` | `{pluginId, removeCache}` | 卸载插件 |
| `updatePlugin` | `{pluginId}` | 更新插件 |
| `cancelPluginOperation` | `{operationId}` | 取消插件操作 |
| `restoreBuiltinPlugin` | `{pluginId}` | 恢复内置插件 |
| `addPluginMarketplace` | `{source, workspaceIdentity?, workspacePath?}` | 添加插件市场 |
| `updatePluginMarketplace` | `{marketplace, workspaceIdentity?, workspacePath?}` | 更新插件市场 |
| `removePluginMarketplace` | `{marketplace, workspaceIdentity?, workspacePath?}` | 移除插件市场 |
| `describePlugin` | `{marketplace, pluginName, workspaceIdentity?, workspacePath?}` | 描述插件 |
| `validatePlugin` | `{source, workspaceIdentity?, workspacePath?}` | 验证插件 |
| `configurePlugin` | `{pluginId, options}` | 配置插件 |

### model-provider channel ★ 3.14.4 已移除
> **⚠ host 3.14.4 起此通道不再注册** — 调用报
> `Channel name 'model-provider' timed out after 1000ms` (真机实测 2026-10-01)。
> 模型列表改走 [model-selection channel](#model-selection-channel-host--3144)。
> 仅 host ≤ 3.12.x 可用:

| 方法 | 参数 | 说明 |
|------|------|------|
| `getAll` | — | 全部模型列表 |
| `getAllCached` | — | 缓存模型列表 |
| `getDisplayOrder` | — | 显示顺序 (通常空) |
| `save` | `{...}` | 保存配置 |
| `onDidChangeProviderRegistry` | — | (listen) 注册表变更 |
| `refreshCodingPlanApiKey` | `{...}` | 刷新 API key |
| `resolveWorkspaceModelSelection` | `{...}` | 解析工作区模型选择 |

### model-selection channel (host ≥ 3.14.4)
> 3.14.4 asar 逆向 + 真机实证 (`getView` 返回 6 个模型)。App 侧
> `relay_client.getModelSelectionView()` 即此调用, 失败自动回退旧通道。

| 方法 | 参数 | 说明 |
|------|------|------|
| `getView` | — | 模型选择视图 (下方结构) |
| `onDidChange` | — | (listen) 视图变更 |

```typescript
// getView 响应 (modelSelectionView):
{
  revision: number,
  providers: [{
    providerId: string,          // 如 "zai"
    providerName?: string,       // 展示名
    models: [{
      modelId: string,           // 如 "glm-4.7"
      config?: {
        visibility?: "visible" | "hidden",   // hidden 不展示 (对齐网页端)
        optionSpecs?: { reasoningLevel?: { values: string[] } },  // 思考级别选项
      },
    }],
  }],
}
// 模型完整 ID = "<providerId>/<modelId>" (switchModelConfig 拆分用)
```

### file channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `listWorkspaceFiles` | `{rootPath}` | 列出工作区文件 |
| `readdir` | `{path, includeHidden?}` | 目录列表 |
| `stat` | `{path}` | 文件信息 (含 `size`) |
| `readTextFile` | `{path, offset?, length?}` | 读取文本 (`truncated: true` 表示被首读上限截断) |
| `readFileRange` | `{path, offset, length}` | 读取原始字节 (`Uint8List`, 2026-12-20 离线 HTML 预览分块读取完整文件) |
| `resolvePath` | `{path}` | 解析路径 |
| `readMediaPreview` | `{path}` | 读取媒体预览 |
| `createScratchWorkspace` | `{name}` | 创建临时工作区 |
| `ensureConversationWorkspace` | — | 确保对话工作区 |
| `copyPath` | `{path}` | 复制路径 |
| `revealInFileManager` | `{path, deleted?, kind?}` | 在文件管理器中显示 |
| `canRevealInFileManager` | `{path}` | 是否可显示 |

### git channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `getChanges` | `{workspacePath, sourceId}` | 获取变更 |
| `refresh` | `{workspacePath, includeBranchComparison?, includeIdentity?}` | 刷新 |
| `getIdentity` | — | Git 身份 |
| `getDiff` | `{workspacePath, path, sourceId}` | 获取 diff |
| `getLocalBranches` | `{workspacePath}` | 本地分支 |
| `createBranchAndSwitch` | `{workspacePath, branchName}` | 创建并切换分支 |
| `switchBranch` | `{workspacePath, targetBranchName}` | 切换分支 |
| `generateCommitMessage` | `{workspacePath, workspaceIdentity?, includeUnstaged?, locale?, conversationContext?, currentSessionFilePaths?}` | 生成提交消息 |
| `getCommitGraph` | `{workspacePath, maxCount?, skip?}` | 提交图 |
| `getIgnoredPaths` | `{workspacePath, paths}` | 忽略路径 |
| `stagePaths` | `{workspacePath, paths}` | 暂存 |
| `commit` | `{workspacePath, message}` | 提交 |

### system channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `info` | — | 系统信息 |
| `listIntegratedTerminalShells` | — | 终端 shell 列表 |

### credential channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `save` | `(credential)` | 保存凭据 |
| `delete` | `(key)` | 删除凭据 |

### oauth channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `getActiveProvider` | — | 当前 provider |
| `handleCallback` | `(callback)` | 处理回调 |
| `logout` | `(target)` | 登出 |
| `restoreCachedSession` | — | 恢复缓存会话 |

### skills channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `list` | `{workspacePath, workspaceIdentity?, provider}` | 技能列表 |
| `setEnabled` | `{workspacePath, skillId, enabled, scope?, provider, workspaceIdentity?}` | 启用/禁用 |
| `deleteSkill` | `{workspacePath, skillId, workspaceIdentity?}` | 删除技能 (plugin scope 报错"请卸载对应插件") |
| `copyToCommon` | `{workspacePath, skillId, workspaceIdentity?}` | 复制到通用目录 (~/.zcode/skills 或工作区) |
| `removeFromCommon` | `{workspacePath, skillId, workspaceIdentity?}` | 从通用目录移除 |

### skill-sync channel (3.7.7 asar 确认)
| 方法 | 参数 | 说明 |
|------|------|------|
| `listLocalUserSkillCandidates` | — | `{candidates:[{id,name,directoryName,description,path,sizeBytes}], maxArchiveBytes}` 扫描 ~/.zcode/skills + ~/.agents/skills |
| `listRemoteUserSkillStatuses` | `{directoryNames, skills?}` | `{statuses:[{directoryName, exists, path}]}` |
| `exportSkillsArchive` | `{skillIds}` | `{archive(base64 tar.gz), archiveBytes, skills}` |
| `importSkillsArchive` | `{archive, overwrite?}` | 解压导入到 ~/.zcode/skills (不支持覆盖) |
| `checkRemoteUserSkillWriteAccess` | — | `{ok, path, error?}` |

> 网页端"新建技能"不走 RPC —— 它创建一个 skill-creator 会话引导用户写 SKILL.md。

### mcp-sync channel (3.7.7 asar 确认)
| 方法 | 参数 | 说明 |
|------|------|------|
| `loadMcpFromUserDirectory` | `{workspacePath}` | `{servers:[{source:"zcodeagentmcp", scope:"user"|"workspace", name, config, enabled, projectPath?, location, file}]}` (workspace 优先) |
| `saveMcpToUserDirectory` | `{action, name, ...}` | action=`set-enabled`{enabled, projectPath?} / `upsert`{config, projectPath?} / 其它=删除; projectPath 存在→workspace 作用域 |
| `listWorkspaceMcpServerStatuses` | `{workspacePath, workspaceIdentity?, mcpServers?, mode?}` | 每服务器运行状态 (connected/toolCount/error), 代理到 zcode-agent |
| `listLocalUserMcpCandidates` | — | `{candidates, localHomeDir}` |
| `listRemoteUserMcpStatuses` | `{names}` | `{remoteHomeDir, statuses}` |
| `exportMcpServers` | `{serverIds}` | `{localHomeDir, servers}` |
| `importMcpServers` | `{archive, overwrite?}` | 导入 |
| `checkRemoteUserMcpWriteAccess` | — | `{ok, path, error?}` |

### plugins channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `setPluginEnabled` | `{workspacePath, pluginId, enabled, workspaceIdentity?}` | 启用/禁用插件 |

### subagents channel (3.7.7 asar 确认)
| 方法 | 参数 | 说明 |
|------|------|------|
| `list` | `{workspacePath, workspaceIdentity?, mode?}` | mode: `allRuntimeScopes`(默认)/`settingsUserOnly`; → `{agents, userAgents, pluginAgents, capability, diagnostics}` |
| `createAgent` | `{provider, config}` | config: `{name(3-50,[a-zA-Z0-9-]), description, systemPrompt, color?, model?, thoughtLevel?, tools?, disallowedTools?, skills?, permissionMode?, maxTurns?, background?, injectAgentsMd?, mcpServers?}` → `{agent}` (写 `<name小写>.md`) |
| `updateAgent` | `{provider, agentId, config, oldFilePath}` | 同上; 重命名时删旧文件 |
| `deleteAgent` | `{agentId, filePath}` | 删除 agent 文件 |
| `setEnabled` | `{agentId, enabled}` | 启用/禁用 |
| `setBuiltInModelOverride` | `{agentName, model, thoughtLevel?}` | 内置 agent 的模型/思考级别覆盖 (model=null 清除) |
| `getPrimaryUserAgentsDirectory` | `{workspacePath?}` | `{path}` |

> AgentEntry: `{id,name,description,systemPrompt,color,model,thoughtLevel,tools,disallowedTools,skills,permissionMode,maxTurns,background,injectAgentsMd,mcpServers,path,scope,source,enabled,readOnly}` (scope=built-in 时 readOnly=true)

### commands channel (3.7.7 asar 确认)
| 方法 | 参数 | 说明 |
|------|------|------|
| `list` | `{workspacePath?, workspaceIdentity?, agentSource?}` | → `{commands, userCommands, pluginCommands, capability}` |
| `writeCommandFile` | `{agentSource?, storageLevel, workspacePath?, config}` | 新建命令; config: `{name, description?, argumentHint?, content/prompt}` |
| `updateCommandFile` | `{agentSource?, storageLevel, workspacePath?, config, oldFilePath}` | 更新命令 |
| `deleteCommandFile` | `{filePath}` | 删除命令文件 |
| `setCommandEnabled` | `{filePath, enabled}` | 启用/禁用 |
| `getPrimaryUserCommandsDirectory` | — | `{path}` 用户命令目录 |

> storageLevel: `user` | `workspace`(需 workspacePath)。

### hooks channel (3.7.7 asar 确认)
| 方法 | 参数 | 说明 |
|------|------|------|
| `loadHooks` | `{workspacePath, workspaceIdentity?}` | → `{hooks:[{id,event,matcher?,type:"command"|"process",command,args?,async?,shell?,statusMessage?,timeout?,enabled,custom?,location:{source,scope}}], hooksEnabled}` (扫 zcode/agents/claude × user+project) |
| `saveHooks` | `{workspacePath, hooks}` | 按 location.scope 拆分写入 user/project 配置; 序列化为 `{enabled, events:{[event]:[{matcher?, hooks:[...]}]}}` |

### settings-sync channel (3.7.7 asar 确认)
| 方法 | 参数 | 说明 |
|------|------|------|
| `detect` | `{workspacePath?, workspaceIdentity?, categories, intent}` | 扫描外部 Agent (claudeCode/codexCli/openCode/openClaw/augment/continue/goose/qwenCode/qode/windsurf/trae/kiroCli/roo/codeBuddy) 的 skills/commands/plugins/mcpServers → `{agents:[{categories:[...]}]}` |
| `importSelected` | `{workspacePath?, workspaceIdentity?, selections:[{category, agent, sourceScope, targetScope, importMode, skillPaths|commandPaths|pluginPaths|mcpServerPaths}]}` | → `{successCount, skippedCount, failedCount, taskResults}` (importMode: symlink/copy) |
| `getFirstRunPromptState` / `markFirstRunPromptHandled` | — | 首次提示 |

### zcode-agent 插件方法 (3.7.7 asar 确认参数)
`getPluginsOverview{workspacePath}` · `listPlugins{workspacePath}` · `getPluginReferenceCatalog{workspacePath, sessionId?}` · `addPluginMarketplace{workspacePath, source, dryRun?, operationId?}` · `removePluginMarketplace{workspacePath, marketplace}` · `updatePluginMarketplace{workspacePath, marketplace?}` · `installPlugin{workspacePath, pluginName, marketplace, scope?, dryRun?, operationId?}` · `cancelPluginOperation{operationId}` · `uninstallPlugin{workspacePath, pluginId?|pluginName?, marketplace?, removeCache?}` · `restoreBuiltinPlugin` · `describePlugin` · `validatePlugin` · `configurePlugin{pluginId, options}` · `listMcpServerStatuses{workspacePath, mcpServers?, mode?}`

### setting channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `get` | `(key: string)` | 获取设置 (无参=全部) |
| `update` | `({...settings})` | 更新设置 (locale, zcodeInteractionBehavior, messageStreamShowReasoning, messageStreamShowTodos, taskAutoArchiveEnabled, taskAutoArchiveOlderThanDays, terminalInheritSystemProfile 等) |
| `updateDataBaseDir` | `(path)` | 更新数据目录 |

> 补充: 新版网页端 /remote/v4 连接 URL 必须带 `t=<毫秒时间戳>` 参数, 否则客户端校验直接报 "Missing or invalid Web remote control relay parameters"。

### usage-stats channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `getEntitlementSnapshot` | `{includeSubscription?, preferredProviderId?, ...}` | 额度快照 |
| `getAppUsageSnapshot` | `{range, timeZone}` | 应用用量 |
| `getCodingPlanUsageSnapshot` | `{range, timeZone, organizationId?, projectId?, preferredProviderId?}` | 编码计划用量 |

### coding-plan-subscription channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `getEnterprisePricing` | `{authenticated}` | 企业定价 |

### feedback channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `create` | — | 创建反馈 |
| `cancelCreate` | — | 取消创建 |
| `comment` | — | 评论 |
| `uploadAttachmentData` | — | 上传附件 |
| `cancelUpload` | — | 取消上传 |

### repo-wiki channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `getOverview` | `{workspacePath, workspaceIdentity?}` | Wiki 概览 |
| `readSummary` | `{workspacePath, workspaceIdentity?}` | 读取摘要 |

### broadcast channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `onMessage` | — | (listen) 广播消息 |

### file-watcher channel
(方法待确认)

### settings-sync channel
(方法待确认)

### output-style channel
(方法待确认)

### memory channel
(方法待确认)

### bots channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `saveBot` | `{bot, credentialValue}` | 保存 Bot |
| `createBindCode` | `{botId, allowedWorkspaces, ttlMs}` | 创建绑定码 |

### terminal channel
| 方法 | 参数 | 说明 |
|------|------|------|
| `resize` | — | 调整终端大小 |

## Channel 枚举全表 (v4, 32个)

| 枚举键 | Channel 名 | 用途 |
|--------|-----------|------|
| File | `file` | 文件操作 |
| Git | `git` | Git 操作 |
| GitCheckpoint | `git-checkpoint` | Git 检查点 |
| System | `system` | 系统 |
| Terminal | `terminal` | 终端 |
| Setting | `setting` | 设置 |
| Credential | `credential` | 凭据 |
| Broadcast | `broadcast` | 广播 |
| ZCodeTask | `zcode-task` | 任务管理 |
| **ZCodeAgent** | **`zcode-agent`** | **AI 对话 (V4 核心)** |
| ZCodeSession | `zcode-session` | 会话管理 (旧接口) |
| Bots | `bots` | Bots |
| Hooks | `hooks` | 钩子 |
| Memory | `memory` | 记忆 |
| OutputStyle | `output-style` | 输出样式 |
| FileWatcher | `file-watcher` | 文件监听 |
| OAuth | `oauth` | OAuth |
| ModelProvider | `model-provider` | 模型提供商 |
| UsageStats | `usage-stats` | 用量统计 |
| CodingPlanSubscription | `coding-plan-subscription` | 编码计划订阅 |
| Skills | `skills` | 技能 |
| SkillSync | `skill-sync` | 技能同步 |
| McpSync | `mcp-sync` | MCP 同步 |
| PluginSync | `plugin-sync` | 插件同步 |
| Plugins | `plugins` | 插件 |
| PluginManagement | `plugin-management` | 插件管理 |
| Subagents | `subagents` | 子代理 |
| Commands | `commands` | 命令 |
| SettingsSync | `settings-sync` | 设置同步 |
| Feedback | `feedback` | 反馈 |
| RepoWiki | `repo-wiki` | 仓库 Wiki |
| PromptAttachmentTransfer | `prompt-attachment-transfer` | 附件传输 |

**v4 新增 Channel**: `SkillSync`, `McpSync`, `PluginSync`, `PluginManagement`, `PromptAttachmentTransfer`

## 订阅模型对比

### v3 (旧)
```
onDynamicSessionEvent(sessionId) → 
  snapshot → state.updated → turn.started → model.streaming(多条) → session.updated → turn.completed
```

### v4 (新)
```
subscribeConversationV4(sessionId) →
  Frame{payload:{kind:"snapshot", snapshot:{...rows}}} →     // 初始快照
  Frame{payload:{kind:"deltas", deltas:[                      // 增量流
    {op:"row.appended", row:{kind:"turnHeader", ...}},
    {op:"row.appended", row:{kind:"userInput", text:"..."}},
    {op:"row.appended", row:{kind:"assistantText", text:"", state:"streaming"}},
    {op:"row.delta", rowId:N, path:"text", append:"Hello"},  // 流式追加
    {op:"row.delta", rowId:N, path:"text", append:" world"},
    {op:"row.upserted", row:{kind:"assistantText", text:"Hello world", state:"complete"}},
    {op:"row.appended", row:{kind:"toolCall", ...}},
    {op:"state.updated", patch:{control:{phase:"completedSuccess"}}}
  ]}}
```

## 流式消息渲染流程 (v4)

1. 收到 snapshot → 初始化所有 rows + state
2. 收到 `row.appended` (assistantText, state=streaming) → 新建消息气泡
3. 收到 `row.delta` (path=text) → 追加文本到消息气泡
4. 收到 `row.upserted` (state=complete) → 标记消息完成
5. 收到 `row.appended` (toolCall, status=pendingApproval) → 显示权限确认 UI
6. 用户确认 → sendConversationCommandV4(resolveInteraction)
7. 收到 `row.upserted` (status=running) → 工具执行中
8. 收到 `row.delta` (path=output.text) → 追加工具输出
9. 收到 `row.upserted` (status=success) → 工具完成
10. 收到 `state.updated` (control.phase=completedSuccess) → 轮次结束

## 已废弃的 v3 方法 (v4 中不存在)

| v3 方法 | 状态 | v4 替代 |
|--------|------|---------|
| `zcode-task.enqueueTaskCommand` | ❌ 不存在 | `zcode-agent.sendConversationCommandV4(sendText)` |
| `zcode-task.respondPermission` | ❌ 不存在 | `zcode-agent.sendConversationCommandV4(resolveInteraction)` |
| `zcode-session.onDynamicSessionEvent` | ❌ 不存在 | `zcode-agent.onDynamicConversationFrame` |
| `zcode-session.setMode` | ❌ 不存在 | `zcode-agent.sendConversationCommandV4(switchCollaborationMode)` |
| `zcode-session.compact` | ❌ 不存在 | `zcode-agent.sendConversationCommandV4(compact)` |
| `zcode-session.stop` | ❌ 不存在 | `zcode-agent.sendConversationCommandV4(stop)` |
| `zcode-session.rewind` | ❌ 不存在 | `zcode-agent.sendConversationCommandV4(applyFileRewind)` |
| `zcode-session.messages` | ❌ 不存在 | `zcode-agent.conversationRowsRangeV4` |
| `zcode-agent.sendPrompt` | ❌ 不存在 | `zcode-agent.sendConversationCommandV4` |

## 仍保留的 v3 方法

| 方法 | 说明 |
|------|------|
| `getTaskSnapshotWithEtag` | 快照 (仍在 zcode-task channel) |
| `model-provider.getAll` | 模型列表 |
| `skills.list` / `skills.setEnabled` | 技能管理 |
| `file.listWorkspaceFiles` 等 | 文件操作 |
| `zcode-task.listTaskList` 等 | 任务列表管理 |
| `zcode-session.createSession` | 创建会话 (但 V4 推荐 createSession command) |
| `zcode-session.readSession` | 读取会话详情 |
| `zcode-session.setModel` / `setThoughtLevel` | 旧接口 (仍可用,但 V4 推荐 switchModelConfig) |

## Git 通道 (channel: "git")

Git 工具复刻的 RPC 通道。服务端实现在桌面 host 进程, 以下 wire 字段名经
「桌面端 3.14.4 host bundle 逆向核实」, 与 spec §4 一致。

客户端接入: `RelayClient.rpcCallMap(channel, method, args)` (通用 Map 缝隙,
body 为 Map 时返回拷贝, 否则包一层 `{'raw': body}`) → `GitApi`
(`lib/core/relay/git_api.dart`) typed 封装。服务端 zod 严格校验,
客户端严格按下表字段发送, 不多传 (可选字段缺省时不发送)。

### 已接入方法 (14 个, GitApi 全覆盖)

| 方法 | 请求参数 (wire) | 响应 (wire) | GitApi 方法 |
|------|----------------|-------------|-------------|
| `getRepositorySummary` | `{workspacePath}` | `summary`: `{branchName?, trackingBranchName?, headRefType?, ahead, behind, …}` (`headRefType=="branch"` 才是正常分支, 其余视为 detached) | `getRepositorySummary` |
| `refresh` | `{workspacePath}` (简用; 桌面端另有 `includeIdentity?`/`includeBranchComparison?`, 未传) | summary (+identity/comparison, 未用) | `refresh` |
| `getChanges` | `{workspacePath, sourceId}` (`sourceId`: `"unstaged"`/`"staged"`/`"branch"`) | `{changes: change[]}`; `change`: `{path, repoRelativePath, workspaceRelativePath, x, y, kind, section, added, removed, isStaged, isUntracked, isConflicted}` (kind: modified/added/deleted/renamed…; section: unstaged/staged/untracked/conflicted) | `getChanges` |
| `getDiff` | `{workspacePath, path, sourceId}` | `{patch?, summary?}` | `getDiff` |
| `getLocalBranches` | `{workspacePath}` | `{headRefType?, currentBranchName?, branches[]}`; 条目 `{name, isCurrent, upstreamName?, commitHash?, commitTimestampMs?}` (服务端已按当前在前/时间倒序排好) | `getLocalBranches` |
| `switchBranch` | `{workspacePath, targetBranchName}` | 结果对象: `{action, branchName?, didChange, created, summary?, issues[]}`; `issues` 条目 `{code, message}`, 非空 = 未成功 (此时 `didChange=false`) | `switchBranch` |
| `createBranchAndSwitch` | `{workspacePath, branchName, startPoint?}` (startPoint 为空字符串时不发送) | 同 `switchBranch` 结果对象 | `createBranchAndSwitch` |
| `getCommitGraph` | `{workspacePath, maxCount, skip}` | `{commits[], hasMore}`; 条目 `{hash, parents[], refs[], subject, authorName?, authoredAtMs?}` (git log `%H %P %an %at %s %D` 解析) | `getCommitGraph` |
| `stagePaths` | `{workspacePath, paths[]}` | void | `stagePaths` |
| `unstagePaths` | `{workspacePath, paths[]}` | void | `unstagePaths` |
| `discardPaths` | `{workspacePath, paths[], staged?}` (staged 默认 false, 缺省不发送) | void | `discardPaths` |
| `generateCommitMessage` | `{workspacePath, includeUnstaged, locale?}` (简参; 桌面端另有 `workspaceIdentity?`/`currentSessionFilePaths?`/`conversationContext?`, 未传) | `{message, …}` (AI 生成在桌面端执行, App 只收结果) | `generateCommitMessage` |
| `commit` | `{workspacePath, message, paths?, stagedOnly?}` (paths 空/false 时不发送) | `{commitHash, summary?}` | `commit` |
| `push` | `{workspacePath}` | 结果对象 (键名实现期核对, App 原样透传 Map) | `push` |

### 未接入 (v1 排除, 3 个)

| 方法 | wire 契约 (预留) | 状态 |
|------|-----------------|------|
| `getIdentity` | `{workspacePath}` → `{userName, userEmail, nameSource?, emailSource?}` | 未接入 |
| `getIgnoredPaths` | `{workspacePath, paths[]}` | 已接入 — app 已封装 (GitApi.getIgnoredPaths / FileApi.getIgnoredPaths, 2026-10-08 项目文件树) |
| `getBranchComparison` | `{workspacePath}` → `{baseRef, headRef, comparisonLabel, changes[]}` | 未接入 |
| `getWorkspaceRepositoryInfo` | `{workspacePath}` | 未接入 |

wire 契约测试: `test/git_api_test.dart` (9 例, 锁定通道名 `git`、方法名、
参数键名与响应解析)。
