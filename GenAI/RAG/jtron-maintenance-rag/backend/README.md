# Jtron Maintenance RAG — Backend

FastAPI app that serves both the JSON API and the built React SPA from the
same origin, terminating TLS itself (uvicorn `--ssl-certfile/--ssl-keyfile`).
Stores users, conversation sessions, messages and citations in Postgres.
Proxies prompts to the DGX Spark RAG service over a long-lived WebSocket and
streams tokens back to the browser via SSE.

Only two containers run: `postgres` + `backend`. There is no separate nginx
container any more — the SPA is baked into the backend image at build time
and served via `app/spa.py`.

## Run with Docker Compose

```bash
cp .env.example .env
# edit .env — at minimum set SECRET_KEY, DGX_RAG_WS_URL, DGX_RAG_BEARER_TOKEN
docker compose up --build -d
```

The site is then at `https://<linux-host>:9000` (self-signed cert — browsers
show a one-time warning until you swap in an IT-issued cert, see below).

### TLS certificate

The compose file mounts a named volume `tlscerts` into `/certs:ro` on the
backend container. uvicorn reads `/certs/server.crt` and `/certs/server.key`.

On a fresh install you need to put those two files into the volume. Easiest:

```bash
# generate a self-signed pair locally and copy it in
openssl req -x509 -newkey rsa:2048 -nodes -days 825 \
    -keyout server.key -out server.crt \
    -subj "/CN=rag.jtron.local/O=Jtron Maintenance RAG" \
    -addext "subjectAltName=DNS:rag.jtron.local,IP:192.168.3.56,IP:127.0.0.1"

docker compose up -d postgres                # create the volume
docker run --rm -v backend_tlscerts:/certs -v "$PWD":/src alpine \
    sh -c 'cp /src/server.crt /src/server.key /certs/ && chmod 600 /certs/server.key'
docker compose up -d backend
```

To replace with an IT-issued cert later, drop the new files into the same
volume the same way and `docker compose restart backend`.

## Run without Docker (dev)

```bash
python -m venv .venv && source .venv/bin/activate
pip install -e ".[dev]"
cp .env.example .env     # edit values
alembic upgrade head
uvicorn app.main:app --reload --port 8080   # HTTP, no TLS
# or with TLS:
# uvicorn app.main:app --port 9000 --ssl-certfile server.crt --ssl-keyfile server.key
```

The Vite dev server (`cd ../frontend && npm run dev`) still works; it proxies
`/auth`, `/sessions`, `/healthz` to this backend. Full production parity is
built into the Docker image.

## Smoke test

```bash
curl -ks https://localhost:9000/healthz

curl -ks -c cookies.txt -X POST https://localhost:9000/auth/register \
  -H 'content-type: application/json' \
  -d '{"email":"me@example.com","password":"correct-horse-battery","display_name":"Me"}'
```

## User management CLI

```bash
docker compose exec backend python -m scripts.users list
docker compose exec backend python -m scripts.users create alice@jtron-tech.com --name Alice
docker compose exec backend python -m scripts.users reset  alice@jtron-tech.com
docker compose exec backend python -m scripts.users delete alice@jtron-tech.com
```

## DGX RAG WebSocket contract (assumed)

Replace `app/rag_client.py` protocol handling once the real contract is known.
Current assumption, sent on one shared WS multiplexed by `request_id`:

- Client → DGX: `{"type":"query","request_id":"...","prompt":"...","history":[...]}`
- DGX → Client: one or more frames with the same `request_id`:
  - `{"type":"token","text":"..."}`
  - `{"type":"citation","source":"...","page":N,"snippet":"...","score":0.8}`
  - `{"type":"error","message":"..."}`
  - `{"type":"done"}`

Bearer auth header is sent on the handshake if `DGX_RAG_BEARER_TOKEN` is set.

## Layout

```
app/
  main.py           FastAPI entry, lifespan, CORS, routers, mount_spa
  spa.py            StaticFiles subclass that falls back to index.html
  config.py         env settings
  db.py             SQLAlchemy engine + session
  models.py         users / sessions / messages / citations
  schemas.py        Pydantic request/response
  deps.py           current_user cookie dep
  auth/             register, login, logout, me, cookie signing
  sessions/         CRUD routes
  messages/         SSE streaming endpoint + list
  rag_client.py     long-lived multiplexed WS client to DGX
alembic/            migrations
scripts/users.py    CLI: list / create / reset / delete users
static/             the built SPA (produced by the Docker build; not committed)
```
