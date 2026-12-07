# 12 - Emby 服务器通信详解（当前实现快照）

> 本文档以 **2026-08-18 分支 `ohos`（commit cbc4b5c）的代码为准**，逐条核对过实现，供与真实 Emby 服务器联调时定位问题使用。
> 与 `10-emby-integration.md`（概览）不同，本文档给出**实际发送的完整端点路径、请求头、请求体、参数，以及每一处解析代码的位置**。

---

## 1. 通信总览与组件装配

### 1.1 组件关系

```
UI (PlayerView / MediaDetailProvider 等)
  │
  ▼
IMediaRepository / PlaybackRepository          ← 抽象接口（domain 层）
  │
  ▼
EmbyMediaRepositoryImpl / EmbyPlaybackRepositoryImpl   ← 编排 + DTO 映射
  │
  ▼
EmbyApiClient                                  ← 唯一 HTTP 出口（Dio 封装）
  ├── EmbyAuthInterceptor                      ← 请求头注入 / 401 处理
  ├── SecurityService                          ← token/userId/password 持久化
  └── CapabilityProber                         ← 设备能力快照（影响 DeviceProfile）
```

### 1.2 装配位置

- `lib/main.dart:320` — `ProxyProvider4` 根据 `AppProvider.selectedServer.config` 创建 `EmbyApiClient`；仅当 config 对象引用变化时重建（`main.dart:339`）。
- `lib/main.dart:351` — 仓库工厂 `MediaRepositoryFactory.createMediaRepository(...)` 按配置类型选择实现。
- `lib/data/datasources/emby_api_client.dart:47` — Dio 实例化：`baseUrl = config.normalizedServerUrl`（**不带 `/emby` 前缀**，所有路径在调用时拼 `/emby/...`），连接超时 10s，接收超时 20s，伪装 Chrome UA。
- **注意**：Jellyfin 复用同一客户端，依赖其 `/emby/*` 兼容前缀；路径是硬编码的 `/emby/...`。

### 1.3 凭据命名空间

`lib/domain/entities/media_service_config.dart:57` — `credentialNamespace = "{type}:{serverUrl小写}:{username小写}"`。token/userId/password 均按此 namespace 隔离存储，切换服务器不串号。

---

## 2. 数据流

### 2.1 认证数据流

**触发**：每个需要 token 的请求前，`EmbyApiClient.get/post` 先调用 `_ensureSession()`（`emby_api_client.dart:160/181`）。

```
_ensureSession (L711)
  → _hasUsableSession (L738)：SecurityService 中 token 与 userId 均非空？
  → 是：直接放行
  → 否：authenticate (L80)
      → 并发去重：_sharedAuthentications（按 namespace 的静态表，L75）+ _ongoingAuthentication
      → _performAuthentication (L112)
          POST /emby/Users/AuthenticateByName
          body: { Username, Pw }，withToken: false
          → EmbyAuthResponse.fromJson（json_serializable 代码生成）
          → 持久化 AccessToken / User.Id / 密码 到 SecurityService (L141-154)
```

**密码来源优先级**（L113-118）：SecurityService 中已存密码 > config.password。密码只在登录时使用一次。

**401 处理**（`lib/data/network/emby_auth_interceptor.dart:51`）：清除该 namespace 的认证会话 → `SessionExpiredNotifier.notifySessionExpired()`（UI 层监听后引导重新登录）。

### 2.2 浏览数据流（列表 / 详情 / 搜索 / 继续观看）

```
Provider（MovieProvider / MediaDetailProvider / AppProvider）
  → EmbyMediaRepositoryImpl（lib/data/repositories/emby_media_repository_impl.dart）
      → authenticate()（确保会话）
      → EmbyApiClient.getXxx(...)
      → EmbyXxxDto.fromJson（原始 JSON 解析）
      → dto.toEntity(serverUrl, sourceType, accessToken)（emby_media_mapper.dart:8）
      → MediaItem（domain 实体，UI 直接消费）
```

各分支：

| 场景 | 仓库方法 | API 调用 |
|------|----------|----------|
| 电影/剧集列表 | `_fetchByType` (L115) | `getMediaItems(includeItemTypes: 'Movie'/'Series')` |
| 详情 | `getMediaDetail` (L36) | `getMediaItemDetail` + 电影额外调一次 `getPlaybackInfo` 拉字幕（L57-81） |
| 可播放项（剧集展开） | `getPlayableItems` (L92) | `getEpisodes(seriesId)` |
| 搜索 | `search` (L216) | `getMediaItems(searchTerm:)`，**失败降级** `getSearchHints`（L239-256） |
| 继续观看 | `getRecentWatching` (L146) | `getContinueWatching` → `_mapResumeItemToEntity`（**不经** `emby_media_mapper.dart`，独立映射 L328） |
| 季/集 | `getSeasons` (L192) / `getEpisodesForSeason` (L164) | `getSeasons` / `getEpisodes(seasonNumber:)` |
| 媒体库 | `getMediaLibraries` (L259) | `getMediaLibraries` |

### 2.3 播放数据流（核心，与服务器协商的完整链路）

入口：`MediaDetailProvider._prefetchPlaybackInfo`（`lib/providers/media_detail_provider.dart:260`）或 `PlayerView._fetchPlaybackPlan`（`lib/ui/responsive/player_view.dart:523`）。

```
EmbyPlaybackRepositoryImpl.getPlaybackPlan (L44)
  ├─ 缓存检查：静态表 _resolvedPlans（TTL 12s，上限 200 条，L18-19）
  │    cacheKey = namespace + itemId + bitrate + requireAvc + 音/字轨 index + playSessionId + preferTranscoding (L57-66)
  │    并发去重：_ongoingPlans
  └─ _loadPlaybackPlan (L104)：
      1. POST /emby/Items/{itemId}/PlaybackInfo（body 见 §5.11）
      2. _pickBestSource (L506)：优先匹配所选音/字轨的源 → supportsDirectPlay 优先 → 有 transcodingUrl 的 → 第一个
      3. _resolvePlaybackAccess (L648)：URL 决策（决策树见 §4）
      4. _mapAudioStreams (L220)：音轨列表（源流为空时回退全源流 L154-159）
      5. _mapMergedSubtitleStreams (L237)：字幕列表（PlaybackInfo 流 + getMediaItemDetail 流合并去重 L167-177）
         └─ _resolveSubtitleDeliveryUrl (L303)：逐条决定字幕交付方式（见 §5 字幕决策）
      6. _parseChapters (L438) / _parseMarkers (L450)：章节、片头片尾标记（ticks → Duration）
      7. _resolveVideoInfo (L465)：分辨率/码率（优先取 URL query 的 MaxWidth/MaxHeight/VideoBitrate）
      8. 组装 PlaybackPlan { url, isTranscoding, playSessionId, mediaSourceId, audioStreams, subtitleStreams, chapters, markers, videoInfo }
```

**播放器消费**：`player_view.dart:407/481` 将 `plan.url` 赋给播放器；播放开始/进度/停止调用 `reportPlaybackAction`（`player_view.dart:842/868` 附近），携带 `plan.playSessionId`。

### 2.4 进度上报数据流（写路径）

`EmbyWatchHistoryRemoteDataSourceImpl`（`lib/data/datasources/emby_watch_history_remote_data_source.dart:46`）→ `EmbyApiClient.reportPlaybackAction`（`emby_api_client.dart:570`）：

| 动作 | 端点 | 备注 |
|------|------|------|
| start | `POST /emby/Sessions/Playing` | |
| progress | `POST /emby/Sessions/Playing/Progress` | 播放中周期上报 |
| stop | `POST /emby/Sessions/Playing/Stopped` | |

- **前置条件**：`playSessionId` 为空直接 return，不发请求（L580-583）——服务器无从关联会话。
- **请求体**（`_buildPlaybackStateBody` L631）：`PositionTicks`（由 `durationToEmbyTicks` 换算）、`RunTimeTicks`（duration>0 时）、`CanSeek: true`、`IsPaused`、`IsMuted: false`、`PlaybackRate: 1`、`RepeatMode: RepeatNone`、`VolumeLevel: 100`，以及可选的 `PlaySessionId`/`MediaSourceId`/`AudioStreamIndex`/`SubtitleStreamIndex`。
- **降级**：返回 400/404/405/501 时（`_isUnsupportedPlaybackEndpoint` L703），改发 `POST /emby/Users/{userId}/PlayingItems/{itemId}`，参数转成 query string（`_buildLegacyPlaybackStateQuery` L671），兼容旧版 Emby/Jellyfin。

### 2.5 连接测试数据流

`lib/data/services/emby_connection_tester.dart`：

- `validate` (L23)：`authenticate()` + `getSystemInfo()` 都成功才算通过。
- `testConnection` (L53)：调 `getPublicSystemInfo()`（**无需认证**），取 `ServerName`/`Version` 展示；错误经 `_describeError` (L76) 转成中文提示（超时/连接失败/状态码）。

---

## 3. 解码逻辑位置索引（JSON → DTO → 实体）

> "解码"全部发生在 data 层；domain 实体不感知 JSON。

| 数据 | JSON→DTO 解码位置 | DTO→实体 / 二次处理位置 |
|------|-------------------|------------------------|
| 登录响应 | `lib/data/models/emby_auth_response.dart:26`（json_serializable 生成 `.g.dart`） | 直接使用，无实体层 |
| 媒体条目 | `lib/data/models/emby/emby_media_item_dto.dart:45` `fromJson` | `lib/data/models/emby/emby_media_mapper.dart:8` `toEntity` |
| 用户数据（进度/已看） | `emby_media_item_dto.dart:99` `EmbyUserDataDto.fromJson` | `_buildPlaybackProgress`（mapper L67） |
| 演职员 | `emby_media_item_dto.dart:126` `EmbyPersonDto.fromJson` | `toEntity` 内 `cast` 映射（mapper L44-61） |
| 播放信息 | `lib/data/models/emby/emby_playback_info_dto.dart:48` `EmbyPlaybackInfoDto.fromJson` | `EmbyPlaybackRepositoryImpl._loadPlaybackPlan` |
| 媒体源 | `emby_playback_info_dto.dart:132` `EmbyMediaSourceDto.fromJson` | 选源/URL 决策（playback repo） |
| 媒体流（音/字/视频轨） | `emby_playback_info_dto.dart:279` `EmbyMediaStreamDto.fromJson` | `_mapAudioStreams` / `_mapMergedSubtitleStreams` |
| 章节 / 片头标记 | `emby_playback_info_dto.dart:340/361` | `_parseChapters` (repo L438) / `_parseMarkers` (repo L450) |
| 继续观看 | `lib/data/models/emby/emby_resume_item_dto.dart:38`（图片 URL 就地构建 L64/L88） | `_mapResumeItemToEntity`（emby_media_repository_impl.dart:328） |
| 媒体库 | `lib/data/models/emby/emby_media_library_dto.dart` | `getMediaLibraries` 内直接映射（repo L259-280） |
| 图片标签 | `lib/data/models/emby/emby_image_tags_dto.dart` | 拼 URL 时取 `imageTags.primary` |

**容错解析器**（`emby_playback_info_dto.dart:1-35`）：`_asInt` / `_asDouble` / `_asBool` / `_asStringMap` 统一处理 Emby 返回的"数字可能是字符串"问题。

### 3.1 ticks（100 纳秒）换算 —— 注意有两套实现

| 位置 | 公式 | 精度 |
|------|------|------|
| `lib/core/utils/emby_ticks.dart:4` `durationToEmbyTicks` | `microseconds * 10` | 精确 |
| `lib/core/utils/emby_ticks.dart:8` `embyTicksToDuration` | `ticks ~/ 10` → 微秒 | 精确 |
| `emby_media_mapper.dart:78-79` `_buildPlaybackProgress` | `ticks ~/ 10000` → **毫秒** | 截断到 ms |
| `emby_media_repository_impl.dart:357-358` `_mapResumeItemToEntity` | `ticks ~/ 10000` → **毫秒** | 截断到 ms |

进度上报用精确版，列表页进度展示用毫秒截断版——两处最多差 0.99ms，功能上无感，但调试时看到 Duration 数值对不上别奇怪。

### 3.2 ID 稳定哈希

Emby 的 Id 是字符串（GUID），本地实体需要 int：`_stableNumericId`（mapper L134）与 `_stableHash`（repo L364）均为 FNV-1a（先尝试 `int.tryParse`，纯数字 ID 直接透传）。两者实现一致，只是返回值类型不同。

### 3.3 图片 URL 拼接（三处，规则一致）

```
Primary : {serverUrl}/emby/Items/{id}/Images/Primary?tag={tag}&maxHeight=720        (mapper L92)
Backdrop: {serverUrl}/emby/Items/{id}/Images/Backdrop/0?tag={tag}&maxWidth=1280     (mapper L104)
人员头像: {serverUrl}/emby/Items/{personId}/Images/Primary?tag={tag}&maxHeight=300  (mapper L131)
季封面  : {serverUrl}/emby/Items/{id}/Images/Primary?tag={tag}&maxHeight=720        (repo L205)
```

**图片 URL 不带 api_key**——Image 组件无法带自定义 header，若 Emby 服务器开启了"禁止匿名图片访问"，图片会全部加载失败。联调时注意这一点（当前实现没有兜底）。
继续观看的封面还有降级：条目无 Primary tag 时回退到 `SeriesPrimaryImageTag` + `SeriesId`（`emby_resume_item_dto.dart:76-83`）。

---

## 4. 播放 URL 决策树（联调播放问题必读）

`_resolvePlaybackAccess`（`emby_playback_repository_impl.dart:648`）：

```
候选 1 serverSuggestedUrl = source.transcodingUrl ?? info.transcodingUrl（加 api_key/UserId/MediaSourceId/PlaySessionId/音字轨 index）
候选 2 directStreamUrl（加同样的授权参数）              ← 服务端推荐直链（DirectStream）
候选 3 客户端自拼 /emby/Videos/{itemId}/stream?Static=true&api_key=...&MediaSourceId=...  ← 兜底（ClientDirect）

_shouldPreferServerSuggestedUrl (L779) 为 true 时：
  ├─ transcodingUrl 为空 → 跳过
  ├─ !source.supportsDirectPlay → 必须转码 → 用候选 1，isTranscoding=true
  ├─ 所选字幕是内嵌图形字幕（pgs/pgssub/sup/dvdsub/sub/idx 且 SubtitleLocationType=InternalStream）→ 需服务端烧录 → 候选 1
  └─ maxStreamingBitrate 有值且 source.bitrate 超限 → 候选 1
否则：优先 directStreamUrl（ServerDirectStream），没有则 ClientDirect
```

**关键点**：
- 转码判定 `isTranscoding` 仅由"是否走了 transcodingUrl"决定（L690-707）。
- ClientDirect 兜底 URL 用 `Static=true`——适合 mp4 单文件，对需要 HLS 的源可能失败。
- `AddApiKeyToDirectStreamUrl` 字段被解析了（`emby_playback_info_dto.dart:180`）但当前代码无条件给所有直链加 api_key，未按该标志判断。

### 字幕交付决策

`_resolveSubtitleDeliveryUrl`（repo L303）对每条字幕流：

```
_shouldUseInternalSubtitleSelection (L381)：直连播放 + 非外挂 + (SubtitleLocationType=InternalStream 或 内嵌图形字幕)
  → 返回 null，由播放器内部选轨
_shouldPreferTranscodedSubtitleDelivery (L359)：非文本字幕 + DeliveryMethod=Encode
  → 走 /emby/Videos/{id}/{mediaSourceId}/Subtitles/{index}/0/Stream.vtt（转码为 VTT）
文本字幕且有 deliveryUrl → 直接使用 deliveryUrl 并附加 api_key + PlaySessionId
其余 → buildSubtitleStreamUrl 按 codec 映射扩展名（subrip→srt, pgs/pgssub→sup, 默认 vtt）（emby_api_client.dart:430-437）
```

---

## 5. API 端点全清单（当前代码实际发送）

Base URL：`{serverUrl}`（如 `http://192.168.1.100:8096`），**所有路径带 `/emby` 前缀**。
除标注 `withToken: false` 外，全部走 `EmbyAuthInterceptor` 附加 `X-Emby-Token`。

### 5.1 认证

| 项 | 值 |
|----|----|
| 端点 | `POST /emby/Users/AuthenticateByName` |
| 参数 | body `{"Username": ..., "Pw": ...}`（`withToken: false`） |
| 返回 | `AccessToken`, `User.Id`, `SessionInfo`, `ServerId` |
| 代码 | `emby_api_client.dart:126-130` |

### 5.2 系统信息

| 项 | 值 |
|----|----|
| 端点 | `GET /emby/System/Info`（带 token）；`GET /emby/System/Info/Public`（`withToken: false`） |
| 用途 | 连接测试、服务器名/版本展示 |
| 代码 | `emby_api_client.dart:204/209` |

### 5.3 媒体库列表

| 项 | 值 |
|----|----|
| 端点 | `GET /emby/Users/{userId}/Views` |
| 返回 | `Items[]`（`EmbyMediaLibraryDto`：Id/Name/CollectionType/Type） |
| 代码 | `emby_api_client.dart:217-233` |

### 5.4 条目列表

| 项 | 值 |
|----|----|
| 端点 | `GET /emby/Users/{userId}/Items` |
| 参数 | `UserId`, `Recursive=true`, `IncludeItemTypes`（Movie/Series/Episode 组合）, `SortBy=DateCreated,SortName` + `SortOrder=Descending`（无搜索词时）, `EnableImages=true`, `EnableImageTypes=Primary,Backdrop,Thumb`, `ImageTypeLimit=1`, `EnableUserData=true`, `EnableTotalRecordCount=true`, `Fields={_embyBaseItemFields}`, `StartIndex=0`, `Limit`（默认 100）, 可选 `ParentId`（媒体库过滤）/`SearchTerm` |
| Fields 常量 | `emby_api_client.dart:23-27`（Overview, OriginalTitle, RunTimeTicks, ProductionYear, CommunityRating, PremiereDate, DateCreated, People, ImageTags, BackdropImageTags, ParentThumbItemId, ParentThumbImageTag, ParentIndexNumber, IndexNumber, SeriesName, SeriesId, SeriesPrimaryImageTag, MediaSources, UserData） |
| 代码 | `emby_api_client.dart:274-310` |

### 5.5 条目详情

| 项 | 值 |
|----|----|
| 端点 | `GET /emby/Users/{userId}/Items/{itemId}` |
| 参数 | 同 §5.4 的图片/Fields/UserData 参数 |
| 代码 | `emby_api_client.dart:328-343` |

### 5.6 搜索

| 项 | 值 |
|----|----|
| 主路径 | `GET /emby/Users/{userId}/Items?SearchTerm=...`（复用 §5.4） |
| 降级路径 | `GET /emby/Search/Hints?UserId&SearchTerm&IncludeItemTypes&Limit=50&EnableImages&EnableImageTypes=Primary&ImageTypeLimit=1` |
| 字段归一 | SearchHints 返回的是 `PrimaryImageTag`/`BackdropImageTag`/`Series`（与 Items 的 `ImageTags`/`SeriesName` 不同），在 `emby_api_client.dart:256-270` 手动归一后再进 `EmbyMediaItemDto.fromJson` |
| 代码 | `emby_api_client.dart:235-272` |

### 5.7 剧集与季

| 项 | 值 |
|----|----|
| 剧集 | `GET /emby/Shows/{seriesId}/Episodes?UserId&SortBy=ParentIndexNumber,IndexNumber&SortOrder=Ascending&StartIndex&Limit&[SeasonNumber]`，图片/Fields 参数同 §5.4（`emby_api_client.dart:483-512`） |
| 季 | `GET /emby/Shows/{seriesId}/Seasons?UserId&EnableImages&EnableImageTypes=Primary&Fields=...`（`emby_api_client.dart:514-532`） |

### 5.8 继续观看

| 项 | 值 |
|----|----|
| 端点 | `GET /emby/Users/{userId}/Items/Resume?Limit=50&StartIndex=0&IncludeItemTypes=Movie,Episode&EnableUserData=true&Fields=...` |
| 响应兼容 | 同时兼容 `{Items: [...]}` 与裸数组两种响应体（`emby_api_client.dart:553-559`） |
| 代码 | `emby_api_client.dart:534-568` |

### 5.9 播放信息（协商核心）

| 项 | 值 |
|----|----|
| 端点 | `POST /emby/Items/{itemId}/PlaybackInfo`，query 仅 `UserId` |
| body | `UserId`, `DeviceId`, `ItemId`, `MaxStreamingBitrate`（来自 CapabilitySnapshot，可由调用方 `maxStreamingBitrate` 上限裁剪）, `AudioStreamIndex`, `SubtitleStreamIndex`, `MediaSourceId`, `PlaySessionId`, `RequireAvc`, `EnableDirectPlay=!preferTranscoding`, `EnableDirectStream=!preferTranscoding`, `EnableTranscoding=true`, `EnablePlaybackRemuxing=!preferTranscoding`, `AllowVideoStreamCopy=true`, `AllowAudioStreamCopy=true`, `DeviceProfile`（见 §6） |
| 返回 | `MediaSources[]`（含 MediaStreams/Chapters/Markers/DirectStreamUrl/TranscodingUrl）、`PlaySessionId`、顶层 `TranscodingUrl` |
| 代码 | `emby_api_client.dart:345-397`；body 构造 L371-388 |

### 5.10 媒体流与字幕流（客户端自拼 URL，不经 Dio）

| 用途 | URL 模板 |
|------|----------|
| 直链兜底 | `{server}/emby/Videos/{itemId}/stream?Static=true&api_key={token}&UserId&MediaSourceId&PlaySessionId`（repo L712-731） |
| 服务端直链 | PlaybackInfo 返回的 `DirectStreamUrl` + `api_key/UserId/MediaSourceId/PlaySessionId`（repo L734-751） |
| 转码流 | PlaybackInfo 返回的 `TranscodingUrl` + 同套授权参数 + `AudioStreamIndex/SubtitleStreamIndex`（repo L753-777） |
| 字幕流 | `{server}/emby/Videos/{itemId}/{mediaSourceId}/Subtitles/{index}/0/Stream.{ext}`，`api_key` + `PlaySessionId` 进 query（`emby_api_client.dart:416-481`） |

这些 URL 交给播放器/网络组件直接访问，因此**只能通过 `api_key` query 认证，无法带 `X-Emby-Token` header**。

### 5.11 进度上报

| 动作 | 端点 | body |
|------|------|------|
| 开始 | `POST /emby/Sessions/Playing` | §2.4 的统一 body |
| 进度 | `POST /emby/Sessions/Playing/Progress` | 同上 |
| 停止 | `POST /emby/Sessions/Playing/Stopped` | 同上 |
| 降级 | `POST /emby/Users/{userId}/PlayingItems/{itemId}` | 同 body + query 参数（`PositionTicks/CanSeek/IsPaused/...` 全字符串化） |

代码：`emby_api_client.dart:570-709`。

---

## 6. DeviceProfile 协商

`EmbyProfileFactory.forCurrentPlatform`（`lib/data/models/emby/emby_device_profile.dart:262`）按 `CapabilitySnapshot.isWeb` 分派；移动/桌面原生用 `getVideoPlayerProfile`（L274）：

- **容器**：mp4/m4v/mov/mkv/webm/ts（DirectPlay 与 DirectStream 相同）
- **视频编码**：h264/hevc/av1/vp8/vp9
- **音频编码**：aac/ac3/eac3/mp3/opus/flac/vorbis/pcm_s16le/pcm_s24le
- **外挂文本字幕**：srt/subrip/ass/ssa/vtt/webvtt（只声明 External 方式，overlay 自行渲染）
- **转码 profile**：HLS ts（h264/hevc + aac/ac3/eac3/mp3/opus，segment 3s）、HTTP ts、HTTP mp4（Static context）、音频转 aac
- `MaxStreamingBitrate/MaxStaticBitrate` 取 `CapabilitySnapshot.maxStreamingBitrate`（由 `CapabilityProber` 从 MediaQuery/平台信息生成，`lib/core/services/capability_prober.dart`）

**联调含义**：Emby 是否触发转码，取决于这份 profile 与片源实际编码的匹配；判断"为什么在转码"时，先对比片源 codec 与上表。

---

## 7. 已知坑与调试要点

1. **两套 ticks 换算**（§3.1）：进度展示用毫秒截断，上报用精确微秒。
2. **图片 URL 无 api_key**（§3.3）：服务器禁止匿名图片时全部封面/海报 404。
3. **对剧集容器直接请求 PlaybackInfo 可能 500**：详情页只对电影预拉字幕（`emby_media_repository_impl.dart:54-56` 注释）。
4. **playSessionId 为空时进度上报被静默跳过**（`emby_api_client.dart:580-583`）：服务器看不到播放会话，继续观看/进度不会记录。排查"进度没同步"先确认 PlaybackInfo 是否返回了 `PlaySessionId`。
5. **SearchHints 与 Items 字段名不一致**：已手动归一（§5.6），但若新增字段解析失败，先看原始响应是哪个形状。
6. **Jellyfin 兼容依赖其 `/emby` 前缀**：路径硬编码 `/emby/...`，Jellyfin 若关闭兼容前缀会全部 404。
7. **降级端点只在 400/404/405/501 触发**（`_isUnsupportedPlaybackEndpoint` L703-709）：500 会直接抛错，不会降级。
8. **401 自动清会话并全局通知**：拦截器层面处理（`emby_auth_interceptor.dart:51-54`），上层不需要 catch。
9. **PlaybackPlan 缓存 12 秒**：切音轨/字轨会生成新 cacheKey 重新协商；但同一 key 的 12 秒内改动不生效（repo L18）。
10. **ClientDirect 兜底用 `Static=true`**：对 HLS 源可能 404/失败；此时应检查为何没走 transcodingUrl/directStreamUrl 分支（§4 决策树）。
11. **连接测试与真实请求路径不同**：`testConnection` 只打公开接口（§2.5），"测试连接成功"不代表认证、媒体库、播放链路可用。
