# MuseAPI-Video 网络修复记录 — 2026-12-10

## 症状

- 参考图报错修好后（见 `REFIMAGE-FIX-2026-12-10.md`），生成仍失败：任务创建成功（200），进度到 25 就报
  `提示词未成功送达后端（Still sending / Delivery not confirmed），终止等待并重试`，额度退回。
- 纯文本对照测试（5 秒、16:9、无参考图）同样在 25 失败，说明与参考图无关。
- 上游日志反复出现：`/api/session 网络请求失败 (ReadTimeout)`、`muse.ai 页面加载超时（未出现聊天输入框）`。

## 根因：上游容器到不了 muse.ai

实测（2026-12-10）：

| 路径 | 结果 |
|---|---|
| 服务器本机直连 muse.ai | 超时 |
| 服务器本机走 Mihomo（127.0.0.1:7890） | 200，约 1 秒 |
| 上游容器直连 muse.ai | 失败 |
| 上游容器走宿主 Mihomo | 开始不通，修好后 200，约 0.7 秒 |

即：服务器直连 muse.ai 不通，必须走 Mihomo 代理；但 Mihomo 只绑了 `127.0.0.1`，容器够不着；
且宿主 UFW 的 INPUT 默认 DROP，容器到宿主端口的流量还被防火墙挡了一道。

## 改动

1. **Mihomo**：`/opt/mihomo/config.yaml` 加 `allow-lan: true`，重启服务。备份：
   `/opt/mihomo/config.yaml.bak-20261210`。重启后监听 `*:7890`，本机 `127.0.0.1:7890`
   照常用（水印工坊不受影响）。
2. **防火墙**：加 UFW 规则，只放行 Docker 网段访问 7890：
   `ufw allow from 172.19.0.0/16 to any port 7890 proto tcp`。
   外网 7890 仍被云安全组挡住（实测超时），代理不会对外暴露。
3. **小号配代理**：上游按账号配代理（`PATCH /admin/accounts/732fe701ca57`，
   `{"proxy": {"server": "http://172.19.0.1:7890"}}`），上游自带代理检测通过
   （代理可达、会话有效、工作区已分配）。代理只存在上游 `accounts.json` 里，不进仓库。
4. **上游内存**：`deploy/docker-compose.yml` 里上游容器上限 512M → **768M**。
   修网络期间曾两次看到 Chromium 渲染进程被 OOM 杀掉（dmesg 有记录），提到 768M 后
   无新增 OOM；但注意——只提内存并没有解决超时，真正的卡点是下面这条额度问题。

## 修后仍超时的真因：小号周额度耗尽

网络修好后提示词能送达了（进度到 40，模型已回复），但视频 15 分钟没回来、平台报
「任务超时」。2026-12-10 14:00 现场抓包看到模型回的是：

> You've reached your usage limit. … Your full weekly usage will reset at 9:41 AM on Sunday, December 13.

上游程序没识别出这句限额提示（它的拒答判断只认“生成失败”类措辞），于是空等到 15 分钟
超时。额度每次都退回来了，没扣费。用户已决定等 **12 月 13 日周日上午 9:41** 额度重置，
已设一次性定时任务周日 9:45 自动查额度并跑首条 9:16、5 秒测试。

## 回滚

- Mihomo：`cp /opt/mihomo/config.yaml.bak-20261210 /opt/mihomo/config.yaml && systemctl restart mihomo`
- UFW：`ufw delete allow from 172.19.0.0/16 to any port 7890 proto tcp`
- 代理：上游 PATCH 该账号 `{"proxy": null}` 或在平台删除账号重绑
- 内存：compose 改回 512M 后 `docker compose up -d upstream`
