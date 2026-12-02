"""dsh-romeo's vision bridge, on a ROMEO login node in front of the gateway.

A request for a model that reads no images (Amazon Ergo) has each image replaced by a description
from a small vision model on ROMEO, then goes to the gateway; everything else passes through
unchanged, streams included. So any client (dsh, Claude Code, Claude Desktop, opencode...) can
paste a screenshot to Ergo. The bridge holds no key: the client's own goes to the gateway, for the
model's request and for the vision model's.

    python3 bridge.py --port 11321 --upstream http://localhost:11318 \
        --text-only dsh-ergo-1m --vision-model dsh-vision-qwen3-vl-32b

OpenAI Chat Completions (image_url), OpenAI Responses (input_image) and Anthropic Messages (image,
tool results included). Descriptions are cached by image, so the history's images are described
once. Python 3.9 with Starlette, uvicorn and httpx: romeollmtool's own environment.
"""

import argparse
import asyncio
import collections
import hashlib
import json
import logging

import httpx
import uvicorn
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import JSONResponse, Response, StreamingResponse
from starlette.routing import Route

PROMPT = (
    "You are the eyes of a coding agent that cannot see images. Describe this image so that the "
    "agent can act on it without seeing it. Transcribe every piece of text exactly as written "
    "(code, commands, error messages, file names, line numbers, numbers, labels), keeping line "
    "breaks for code and terminal output. Then describe what matters: the kind of image "
    "(terminal, editor, web page, form, chart, diagram, photo), the layout, states such as "
    "disabled buttons, highlighted fields or error colours, and for a chart its axes, series and "
    "values. Be factual and complete; do not guess what is not visible."
)
HOP = {"host", "content-length", "transfer-encoding", "connection", "keep-alive", "accept-encoding",
       "content-encoding", "upgrade", "proxy-authorization", "te", "trailer"}
log = logging.getLogger("vision-bridge")


class Bridge:
    def __init__(self, upstream, text_only, vision_model, label, cache_size=512, timeout=180.0):
        self.upstream = upstream.rstrip("/")
        self.text_only = set(text_only)
        self.vision_model = vision_model
        self.label = label
        self.cache = collections.OrderedDict()
        self.cache_size = cache_size
        self.inflight = {}
        self.client = httpx.AsyncClient(timeout=httpx.Timeout(None, connect=20.0))
        self.vision_timeout = timeout
        self.sem = asyncio.Semaphore(8)

    # ---------------------------------------------------------------- images in a request

    @staticmethod
    def image_url_of(part):
        """The data: or http(s) URL of an image part, None when the part is not an image."""
        if not isinstance(part, dict):
            return None
        kind = part.get("type")
        if kind == "image_url":  # OpenAI Chat Completions
            url = part.get("image_url")
            return url.get("url") if isinstance(url, dict) else url
        if kind == "input_image":  # OpenAI Responses
            url = part.get("image_url")
            return url.get("url") if isinstance(url, dict) else url
        if kind == "image":  # Anthropic Messages
            src = part.get("source") or {}
            if src.get("type") == "base64":
                return "data:%s;base64,%s" % (src.get("media_type", "image/png"), src.get("data", ""))
            if src.get("type") == "url":
                return src.get("url")
        return None

    def collect(self, node, found):
        """Every image part, depth first (tool results included), as (container, index, url, kind)."""
        if isinstance(node, list):
            for i, item in enumerate(node):
                url = self.image_url_of(item)
                if url:
                    found.append((node, i, url, item.get("type")))
                else:
                    self.collect(item, found)
        elif isinstance(node, dict):
            for key, value in node.items():
                if key in ("content", "messages", "input", "output") or isinstance(value, (list, dict)):
                    self.collect(value, found)

    @staticmethod
    def context_of(body):
        """The last user words, to point the description at what is asked (2000 characters)."""
        msgs = body.get("messages") or body.get("input") or []
        if isinstance(msgs, str):
            return msgs[-2000:]
        for msg in reversed(msgs if isinstance(msgs, list) else []):
            if not isinstance(msg, dict) or msg.get("role") != "user":
                continue
            content = msg.get("content")
            if isinstance(content, str):
                return content[-2000:]
            texts = [p.get("text", "") for p in content or [] if isinstance(p, dict) and p.get("type") in ("text", "input_text")]
            if any(texts):
                return " ".join(texts)[-2000:]
        return ""

    async def describe(self, url, auth, context):
        key = hashlib.sha256(url.encode()).hexdigest()
        if key in self.cache:
            self.cache.move_to_end(key)
            return self.cache[key]
        if key in self.inflight:  # the same image in parallel requests: described once
            return await self.inflight[key]
        fut = asyncio.get_running_loop().create_future()
        self.inflight[key] = fut
        try:
            text = await self._describe(url, auth, context)
            if not text.startswith("("):  # failures are not cached: the next request tries again
                self.cache[key] = text
                while len(self.cache) > self.cache_size:
                    self.cache.popitem(last=False)
            fut.set_result(text)
            return text
        except BaseException as exc:  # noqa: BLE001
            fut.set_result("(not described: %s)" % exc)
            raise
        finally:
            del self.inflight[key]

    async def _describe(self, url, auth, context):
        prompt = PROMPT + ("\n\nWhat the user wrote with it, for context: " + context if context else "")
        body = {"model": self.vision_model, "temperature": 0.2, "max_tokens": 2048,
                "messages": [{"role": "user", "content": [
                    {"type": "image_url", "image_url": {"url": url}},
                    {"type": "text", "text": prompt}]}]}
        try:
            async with self.sem:
                r = await self.client.post(self.upstream + "/v1/chat/completions", json=body,
                                           headers={"Authorization": auth}, timeout=self.vision_timeout)
        except httpx.HTTPError as exc:
            return "(not described: the vision model did not answer: %s)" % type(exc).__name__
        if r.status_code != 200:
            hint = "it is not running yet or still loading: dsh-romeo --status" if r.status_code in (404, 502, 503) else r.text[:200]
            return "(not described: the vision model answered HTTP %d, %s)" % (r.status_code, hint)
        try:
            return r.json()["choices"][0]["message"]["content"].strip()
        except (KeyError, IndexError, ValueError, AttributeError):
            return "(not described: the vision model's answer could not be read)"

    async def rewrite(self, body, auth):
        """Images of a request for a text-only model replaced by their descriptions; their count."""
        found = []
        self.collect(body.get("messages", body.get("input")), found)
        if not found:
            return 0
        context = self.context_of(body)
        texts = await asyncio.gather(*(self.describe(url, auth, context) for _, _, url, _ in found))
        for n, ((container, i, _, kind), text) in enumerate(zip(found, texts), 1):
            note = ("[Image %d, described by %s on ROMEO because %s reads no images. Its description "
                    "follows; ask the user if something you need is not in it.]\n%s\n[End of image %d]"
                    % (n, self.label, body.get("model"), text, n))
            container[i] = {"type": "input_text" if kind == "input_image" else "text", "text": note}
        return len(found)

    # ---------------------------------------------------------------- the proxy

    async def handle(self, request: Request):
        path = request.url.path
        query = ("?" + request.url.query) if request.url.query else ""
        headers = {k: v for k, v in request.headers.items() if k.lower() not in HOP}
        raw = await request.body()
        if request.method == "POST" and path.rstrip("/").endswith(("/chat/completions", "/messages", "/responses")):
            try:
                body = json.loads(raw)
            except ValueError:
                body = None
            if isinstance(body, dict) and body.get("model") in self.text_only:
                auth = request.headers.get("authorization") or ("Bearer " + request.headers.get("x-api-key", ""))
                n = await self.rewrite(body, auth)
                if n:
                    raw = json.dumps(body).encode()
                    log.info("%s: %d image(s) described for %s", path, n, body.get("model"))
        upstream = self.client.build_request(request.method, self.upstream + path + query, headers=headers, content=raw)
        resp = await self.client.send(upstream, stream=True)
        out_headers = {k: v for k, v in resp.headers.items() if k.lower() not in HOP}

        async def body_iter():
            try:
                async for chunk in resp.aiter_raw():
                    yield chunk
            finally:
                await resp.aclose()

        return StreamingResponse(body_iter(), status_code=resp.status_code, headers=out_headers)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--upstream", required=True, help="the gateway, e.g. http://localhost:11318")
    ap.add_argument("--text-only", action="append", default=[], help="a served model that reads no images")
    ap.add_argument("--vision-model", required=True)
    ap.add_argument("--label", default="a vision model")
    args = ap.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    logging.getLogger("httpx").setLevel(logging.WARNING)
    bridge = Bridge(args.upstream, args.text_only, args.vision_model, args.label)

    async def health(_):
        return JSONResponse({"bridge": "dsh-romeo vision", "upstream": bridge.upstream,
                             "text_only": sorted(bridge.text_only), "vision_model": bridge.vision_model,
                             "cached": len(bridge.cache)})

    app = Starlette(routes=[Route("/dsh-romeo-vision", health),
                            Route("/{path:path}", bridge.handle, methods=["GET", "POST", "PUT", "DELETE", "PATCH", "OPTIONS"])])
    uvicorn.run(app, host=args.host, port=args.port, log_level="warning", timeout_keep_alive=75)


if __name__ == "__main__":
    main()
