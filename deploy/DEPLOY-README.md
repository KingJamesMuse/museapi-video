# MuseAPI-Video · 服务器 Docker 部署说明

部署目标：`/opt/museapi-video`，两个容器（platform + upstream），只绑 `127.0.0.1`。
本包只做本地准备，**没有碰过服务器登录，没有写过任何服务器地址、SSH 账号、密码或 token**。
审计依据：仓库提交 `31052244554ff798834a9451a74107a8e5544a89`（详见同目录 `AUDIT.md`）。

## 0. 部署包文件清单

| 文件 | 作用 |
|---|---|
| `docker-compose.yml` | 两个服务定义：端口、内存上限、挂载、健康检查、日志轮转 |
| `docker/Dockerfile.platform` | 平台镜像：Node 24 多阶段构建（先 build web，再跑 server），含扩展 zip 打包 |
| `docker/Dockerfile.upstream` | 上游镜像：Python 3.11 + Debian Chromium（含中文字体），在上游自带 Dockerfile 基础上换 DaoCloud / 华为云镜像源 |
| `.env.example` | 环境变量模板，密钥留空；`deploy.sh` 会现场生成 |
| `deploy.sh` | 服务器部署脚本：打 prev 回滚标签 → 构建 → 滚动重建 → 60 秒健康检查 → 失败自动回滚 |
| `nginx-museapi-video.conf` | nginx 反代片段，**仅作参考**，不要直接写 `/etc/nginx` |
| `DEPLOY-README.md` | 本文件 |
| `AUDIT.md` | 仓库审计发现（启动方式、依赖、坑） |
| `repo/`（本机） | 已克隆的仓库副本，供审计；推送到服务器时在服务器上重新克隆到 `/opt/museapi-video/repo`（`deploy.sh` 首次运行会自动克隆） |

## 1. 推送到服务器（主 agent / 用户操作，本包不含凭证）

```bash
# 1) 把本包（不含 repo/，不含已填好的 .env）传到服务器 /opt/museapi-video/
#    传完后服务器上应有：docker-compose.yml、docker/、.env.example、deploy.sh、nginx-museapi-video.conf
# 2) 在服务器上执行：
cd /opt/museapi-video
bash deploy.sh
```

`deploy.sh` 会做的事：检查 docker/compose/openssl/curl → 首次克隆仓库 → 没有 `.env` 就复制并生成随机密钥（`MUSE_SHARED_KEY`、`JWT_SECRET`、`ADMIN_PASSWORD`）→ 校验 compose → 打 `prev` 标签 → `build --pull` → `up -d` → 60 秒健康检查 → 失败回滚。

## 2. 部署后验证（按顺序，每步都要过）

```bash
cd /opt/museapi-video
docker compose ps                          # 两个容器都 Up，且 upstream 显示 (healthy)
docker compose logs --tail=100 platform    # 应有“平台后端已启动 http://0.0.0.0:8787”
docker compose logs --tail=100 upstream    # uvicorn 已起，Chromium 能拉起
curl -s http://127.0.0.1:8787/api/health   # 应返回 {"ok":true,...}
curl -s http://127.0.0.1:18610/healthz     # 应返回 ok（上游健康端点）
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8787/   # 前端 200
free -m                                     # 看剩余内存，见第 5 节
```

再进浏览器：`http://127.0.0.1:8787`（或接好 nginx 后的对外地址）→ 用 `.env` 里的管理员账号登录 → `/accounts`。

## 3. 账号导入（服务器上只能用这两种）

- **首选方式二：一键绑定。** 平台生成 20 分钟有效的一次性绑定码 → 本机 Chrome 装扩展（平台 `/download` 提供 `museapi-video-extension.zip`，构建期已打包）→ 扩展读本机已登录 muse.ai 的 Cookie 提交。**只导小号，不要用主力账号。**
- **备选方式三：手动粘贴。** 从本机浏览器 Network 面板复制完整 Cookie 头，必须含 `hatch_sess`，到平台粘贴导入。
- **方式一自动导入（CDP）在服务器上不可用：** 它要连本机 Chrome 的调试端口读 Cookie，服务器没有桌面 Chrome、也没有登录态，不要试。
- **方式四上游面板直连：** 仅调试用，`http://127.0.0.1:18610/admin`，导入的账号归属为空（公共池），不要在生产里用。

导完点账号卡片“检测”，再点“点此查询”看周额度。额度不会自动刷新，是手动触发 + 60 秒缓存。

## 4. 生成验收（ smoke test）

1. `/create` 写 1 条英文提示词，选 9:16、5 秒，点生成；任务应从排队 → 生成中 → 完成，能预览、能下载 MP4。
2. 再测 1 条带参考图的（`@图` 引用），确认分流正常。
3. 仓库自带体检（可选，在服务器仓库目录里跑）：`node scripts/acceptance.mjs`。

## 5. 内存账本（1.7G 服务器，最紧的一环）

| 占用 | 约数 |
|---|---|
| Nexus Hub 容器 | 约 70M（限 768M） |
| MySQL（低配后） | 约 160M |
| 平台 platform | 限 256M |
| 上游 upstream + Chromium | 限 512M |
| 合计上限 | 约 1.0G，占满可用内存 |

- 上游的 Chromium 是峰值大头，生成时才真正吃内存；**不生成时建议停上游**：`docker compose stop upstream`，用时再 `docker compose start upstream`。
- 上游自带 compose 里的 `shm_size: 2gb` 已改成 `256m`，不要改回去。
- 并发已压到 2（`MUSE2API_CONCURRENCY=2`），不要调高。
- 生成的视频及时转存 Google Drive「勒布朗剪辑成品」并清理 `./data/platform/media` 与 `./data/upstream/media`，磁盘只剩约 27G。

## 6. 回滚与启停

```bash
cd /opt/museapi-video
docker compose down && docker compose up -d          # 重启
docker compose stop upstream                          # 闲时停上游省内存
docker compose start upstream                         # 用时再起
# 手动回滚到上一次镜像（deploy.sh 健康检查失败时会自动做一次）：
docker tag museapi-video-platform:prev museapi-video-platform:latest
docker tag museapi-video-upstream:prev museapi-video-upstream:latest
docker compose up -d --force-recreate
# 彻底停掉并保留数据（数据在 ./data/，不删）：
docker compose down
```

## 7. 排错看哪里

| 现象 | 看哪里 / 怎么办 |
|---|---|
| 平台打不开 / 502 | `docker compose logs --tail=200 platform`；先确认 `curl http://127.0.0.1:8787/api/health` 通不通，再查 nginx（`proxy_read_timeout 600s`、`proxy_buffering off` 是否配了） |
| 上游起不来 / 生成卡住 | `docker compose logs --tail=200 upstream`；上游第一次拉 Chromium 慢，超过 15 分钟任务自动判失败 |
| 生成提示“没有可用账号” | `/accounts` 看账号状态：异常多半是 Cookie 过期（会话约 48 小时），重新导入；点“检测”确认 |
| 平台调上游 401 | 两边密钥不一致：检查 `.env` 的 `MUSE_SHARED_KEY` 是否为空或被改过，改完要 `docker compose up -d --force-recreate` |
| 构建时拉镜像超时 | Dockerfile 基础镜像已走 DaoCloud；若仍超时，检查服务器 Docker daemon 的 registry-mirrors / 代理（Mihomo）是否正常，不要改 Nexus 的配置 |
| 构建时 npm/pip 超时 | npm 已走 npmmirror，pip 已走华为云；若仍失败，先确认服务器出口网络，再看是不是磁盘满了（`df -h`） |
| 内存被打满 / 容器被 OOM kill | `docker stats --no-stream`、`dmesg | grep -i oom`；先 `stop upstream`，不要调高内存上限 |

容器日志走 stdout/stderr，用 `docker compose logs` 看；不要去容器里找 `server/server.log`（那是裸机启动的日志路径，Docker 模式下不用）。

## 8. 安全清单（上线前逐项勾）

- [ ] `.env` 的 `MUSE_SHARED_KEY`、`JWT_SECRET`、`ADMIN_PASSWORD` 都是现场生成的随机值，不是公开默认值
- [ ] `ALLOW_REGISTER=0`（已在 `.env.example` 里默认关掉）
- [ ] 18610 只绑 `127.0.0.1`，没有在 nginx 里反代上游
- [ ] 只绑了小号，没导主力 Muse 账号
- [ ] 管理员密码已另外记好；部署日志里出现过一次明文密码，不要外传日志
- [ ] `./data/` 已纳入备份（平台 `studio.db` + 媒体，上游 `accounts.json` + 媒体）

## 9. 已知风险（部署前用户已知情）

1. **非官方逆向，随时可能失效：** muse.ai 改版面/接口就断，等上游作者更新；不要当生产主力。
2. **会话约 48 小时过期：** 到期账号变“异常”，重新导入一次即可；“保活”不保证成功。
3. **账号风控：** 自动化操作可能触发风控，只用小号、只绑自己的账号。
4. **平台层无 License 声明：** 自己用可以，对外提供服务/改了再分发要先联系作者。
5. **构建期内存：** 前端 Vite 构建 + 镜像构建在 1.7G 服务器上较吃力，已有 1G swap 兜底；若构建时 OOM，改在资源更宽松的机器上构建再推镜像（见 AUDIT.md 缺口）。
