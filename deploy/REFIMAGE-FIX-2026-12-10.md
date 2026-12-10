# 参考图生成失败修复（2026-12-10）

## 现象

快捷创作页带参考图点生成，报错：

> 创建任务失败：`images[0]: 参考图本地路径被拒绝；如确需读取服务器文件，请显式设置 MUSE2API_REF_IMAGE_LOCAL_FILES=1`

不带参考图的生成不受影响；无限画布不受影响（它传字符串）。

## 根因

前端快捷创作页传参考图用的是 `{ url, mime }` 对象形式（`Create.jsx:160`），
后端 `normalizeRefs`（`server/src/routes/generate.js`）只对**字符串**形式的
`/uploads/` 路径转 data URL，对象形式的 `url` 直接原样透传给上游。
上游收到 `/uploads/xxx.jpeg` 这样的本地路径，因 `MUSE2API_REF_IMAGE_LOCAL_FILES`
默认是 0 而拒绝。

## 修复

`server/src/routes/generate.js`：

- `toDataUrl` 增加 `/media/` 目录支持（已生成作品也可作参考图）；
- `normalizeRefs` 的对象分支里，`/uploads/`、`/media/` 开头的 `url` 也转 data URL，
  转失败（文件不存在）则丢弃该引用，不再把本地路径发给上游；
- 字符串分支同样补上 `/media/`。

不改上游 `muse2api/`，不设 `MUSE2API_REF_IMAGE_LOCAL_FILES=1`（上游容器读不到平台
容器的上传目录，开了也没用，data URL 才是这条链路原本的设计）。

## 验证

2026-12-10 服务器上实测：带 3 张参考图创建 10s、1:1 视频任务返回 200、拿到上游
任务号，参考图这关通过。后续生成在上游送提示词阶段失败是另一回事（见下）。

## 未解决：生成阶段「提示词未成功送达后端」

带参考图任务创建成功后，两次在进度 25% 失败，报错
「提示词未成功送达后端（Still sending / Delivery not confirmed），终止等待并重试」，
积分已退还。查上游 `engine.py`，这是发出提示词 30 秒后页面仍显示 Still sending、
模型毫无回复——无头浏览器到 muse.ai 后端的连接卡住了。已试过重启上游容器换新
浏览器页再重试。待继续排查（会话/保活状态、换纯文本任务对照）。
