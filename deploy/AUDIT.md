# MuseAPI-Video · 仓库审计（AUDIT.md）

审计方式：仅用纯文本查看读了仓库文件，**没有执行仓库里的任何代码**（没有跑 `start.ps1`、没有 `npm install`、没有 `pip install`、没有在仓库里跑 git / 构建 / 测试命令；见末尾“未验证项”）。
审计对象：`~/workspace/museapi-video/repo`，提交 `31052244554ff798834a9451a74107a8e5544a89`
（`git log` 首行 `3105224 docs: add Felix AI tools shop link`；与 2026-12-10 上午浏览器核查的 Current commit 一致）。

## 1. 仓库结构

- `start.ps1 / stop.ps1`：Windows 一键启停（唯一官方启动方式）
- `server/`：平台后端 Node + SQLite（`src/index.js` 入口）
- `web/`：前端 React + Vite + Tailwind
- `upstream/muse2api/`：上游引擎 Python FastAPI（未改动的第三方项目，版本见 `version.json`：1.6.9，2026-11-05）
- `extension/`：一键绑定浏览器扩展
- `scripts/`：验收/测试脚本（`acceptance.mjs` 等）
- `docs/prototypes/`、`recon/`：原型与逆向调研文件，与部署无关

## 2. 启动方式（start.ps1 的实际步骤）

Windows 下 `.\start.ps1` 依次做 6 件事，Linux/Docker 下要逐项替代：

1. Python：用 `LOCALAPPDATA\Programs\Python\Python311\python.exe` 建 `.venv`，`pip install -r upstream/muse2api/requirements.txt`
2. 后端依赖：`server/` 下 `npm install`；没有 `server/.env` 就从 `server/.env.example` 复制
3. 前端产物：没有 `web/dist/index.html` 就 `npm install` + `npm run build`（`-Build` 强制重建；`-Dev` 另起 Vite 5173）
4. 上游：`python -m uvicorn app:app --host 127.0.0.1 --port 18610`，等 `/healthz`（45 秒）
5. 平台：`node src/index.js`，等 `/api/health`（30 秒）
6. 扩展包：把 `extension/` 打成 `server/public/museapi-video-extension.zip` 供下载

`stop.ps1` 是按端口（8787/18610/5173）杀进程 + 清带 `19210|muse2api` 的 Chrome，Windows 专属，Linux 下由 `docker compose down/stop` 替代。

Docker 替代方案（本部署包的做法）：上游与平台各一个镜像，`docker compose up -d` 一次拉起；
构建期完成步骤 1–3、6，运行期只做步骤 4–5。WMI 后台进程、端口探测、自动重启 Chrome 等 Windows 逻辑全部丢弃。

## 3. 依赖版本

| 层 | 依赖 | 来源 |
|---|---|---|
| 平台 | Node.js 20+（README 说法），但 `server/src/db.js` 用了 `node:sqlite` 的 `DatabaseSync`，该 API 需要 **Node 22+**，所以镜像用 Node 24 | `server/package.json`：express ^4.21.2、dotenv ^16.4.7、jsonwebtoken ^9.0.2、bcryptjs ^2.4.3、multer ^1.4.5-lts.1；无 devDependencies，`npm ci --omit=dev` 即可 |
| 前端 | Node 20+，Vite 6、React 18.3、Tailwind 4 | `web/package.json`；构建产物 `web/dist`，由平台 `express.static` 挂载 |
| 上游 | Python 3.11 | `upstream/muse2api/requirements.txt`：fastapi>=0.115、uvicorn[standard]>=0.32、pydantic>=2.9、requests>=2.32、websocket-client>=1.8、python-multipart>=0.0.9 |
| 浏览器 | Chromium（上游 Dockerfile 用 Debian `chromium` 包 + `fonts-wqy-zenhei` 中文字体），`MUSE2API_CHROMIUM=/usr/bin/chromium`，CDP 端口 19210 | `upstream/muse2api/Dockerfile`、`config.py` |

## 4. .env 变量（实测读到的）

平台 `server/.env.example` 与 `server/src/config.js` / `src/index.js`：
- `HOST`（默认 127.0.0.1，容器内必须改 0.0.0.0）、`PORT`（8787）
- `MUSE_BASE`（默认 `http://127.0.0.1:18610`，容器内改 `http://upstream:18610`）
- `MUSE_KEY`（示例值是公开默认值，必须改；且必须与上游 `MUSE2API_KEY` 相同，平台用 `Authorization: Bearer <MUSE_KEY>` 调上游）
- `JWT_SECRET`（示例 `change-this-to-a-long-random-string`）、`JWT_DAYS=14`
- `ADMIN_EMAIL` / `ADMIN_PASSWORD`（默认 `admin@muse.local / admin123456`）
- `ALLOW_REGISTER`（默认 `1`，即开放注册；上线必须设 `0`）
- `DATA_DIR`（默认 `server/data`，容器内用 `/data`）
- `PUBLIC_BASE`、`PRICE_VIDEO_BASE=10`、`PRICE_VIDEO_PER_SEC=2`、`PRICE_IMAGE=5`、`SIGNUP_CREDITS=100`

上游 `upstream/muse2api/config.py`（注意与 README 不一致的两处）：
- `MUSE2API_KEY`（默认空）、`MUSE2API_HOST`、`MUSE2API_PORT=18610`
- `MUSE2API_VIDEO_TIMEOUT`：代码默认 **600** 秒，README 写 900；部署包按 README 取 900
- `MUSE2API_CONCURRENCY`：代码默认 **8**，README 写 2；部署包按服务器内存取 2
- `MUSE2API_IMAGE_TIMEOUT=240`、`MUSE2API_CHAT_TIMEOUT=300`、`MUSE2API_CDP_PORT=19210`
- `MUSE2API_PROFILE_ROOT` 默认 `$HOME/muse2api-profiles`；上游 Dockerfile 里是 `/root/muse2api-profiles`

## 5. 数据目录与日志

- 平台：`server/data/`（`.gitignore` 已忽略）→ SQLite `studio.db`（WAL 模式）+ `media/`（成品视频/图片）+ `uploads/`（参考素材）；`server/src/config.js` 的 `DATA_DIR` / `DB_FILE` / `MEDIA_DIR` 定义了这三处
- 上游：`/app/data/`（`accounts.json`、`tasks.json`、`media/`、`downloads/`）+ 浏览器 profile `/root/muse2api-profiles`；上游 Dockerfile 有 `VOLUME ["/app/data"]`
- 日志（裸机）：`server/server.log`、`upstream/muse2api/server.log`；Docker 模式下进程前台运行，日志走 stdout/stderr，用 `docker compose logs` 看
- 备份：打包平台 `./data/platform` + 上游 `./data/upstream` 即可；profile 目录可单独备份，不丢账号也能重建

## 6. 审计发现的关键坑

1. **Node 版本坑：** README 只说 Node 20+，但 `node:sqlite` 要 Node 22+；用 Node 20 镜像会在启动时直接报错。部署包用 Node 24。
2. **前端产物路径坑：** 平台用 `path.join(ROOT, '..', 'web', 'dist')` 挂载前端，镜像内必须是 `/app/server` 与 `/app/web/dist` 的兄弟结构；只拷 `server/` 的镜像会起后端但打不开页面。
3. **密钥一致坑：** 平台 `MUSE_KEY` 与上游 `MUSE2API_KEY` 必须相同，否则平台调上游 401。部署包只用一个 `MUSE_SHARED_KEY` 分别注入两边。
4. **开放注册坑：** `ALLOW_REGISTER` 默认 1，上线不关等于任何人能注册。部署包默认 0。
5. **明文密码进日志：** `server/src/index.js` 的 `bootstrap()` 在创建管理员时把 `email / password` 直接 `console.log` 出来；部署日志不要外传。
6. **shm 坑：** 上游自带 `docker-compose.yml` 写 `shm_size: 2gb`，1.7G 服务器放不下；部署包改成 256m。
7. **并发坑：** 上游代码默认并发 8，README 写 2；1.7G 服务器必须用 2。
8. **CDP 自动导入在服务器上不可用：** 方式一要连本机 Chrome 调试端口读 Cookie，服务器无桌面 Chrome、无登录态；服务器部署只能用一键绑定（扩展）或手动粘贴 Cookie。
9. **健康端点：** 平台 `GET /api/health`，上游 `GET /healthz`；部署脚本与 compose 健康检查都用这两个。

## 7. 未验证项（本地无法完成，需在服务器上补）

- 本机没有 Docker（`docker: command not found`），**没有跑 `docker compose config`、没有构建任何镜像**；compose 与 Dockerfile 只做了文本层面的核对（见下“本地验证”）。
- 没有执行仓库代码：没有 `npm install`、`pip install`、`npm run build`、没有跑 `scripts/acceptance.mjs`，没有启动 Chrome 做生成测试。
- 上游 Chromium 在 256m `/dev/shm` 下是否稳定、Vite 构建在 1.7G 服务器上是否 OOM，均未实测；若构建 OOM，备选是在资源更宽松的机器上构建镜像再推到服务器（或直接传镜像 tar 包）。

## 8. 本地验证结果（只针对本部署包自己的文件，不含仓库代码执行）

- `bash -n deploy/deploy.sh`：语法通过（待在服务器上实测整条流程）。
- `docker-compose.yml` / 两份 Dockerfile / `.env.example`：文本核对通过（端口、内存上限、挂载路径、镜像源前缀、健康检查端点与审计发现逐项对应）。
- 未做：`docker compose config`（本机无 Docker）、镜像构建、容器启动、生成测试——这些只能在服务器上做，步骤见 `DEPLOY-README.md`。
