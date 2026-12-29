import type { IncomingMessage, ServerResponse } from "node:http";
import { promisify } from "node:util";
import { gzip } from "node:zlib";

const compress = promisify(gzip);

/** 会原样告诉客户端的错误。code 给程序判断，kind 是更细的原因，界面文案由 App 决定 */
export class HttpError extends Error {
  status: number;
  code: string;
  kind: string | undefined;
  constructor(status: number, code: string, message = code, kind?: string) {
    super(message);
    this.status = status;
    this.code = code;
    this.kind = kind;
  }
}

export async function readJSON(req: IncomingMessage, limit = 64 * 1024): Promise<Record<string, unknown>> {
  if (Number(req.headers["content-length"] ?? 0) > limit) throw new HttpError(413, "too_large");
  const chunks: Buffer[] = [];
  let size = 0;
  for await (const chunk of req as AsyncIterable<Buffer>) {
    size += chunk.length;
    if (size > limit) throw new HttpError(413, "too_large");
    chunks.push(chunk);
  }
  let value: unknown;
  try { value = JSON.parse(Buffer.concat(chunks).toString("utf8")); } catch { throw new HttpError(400, "bad_json"); }
  if (typeof value !== "object" || value === null || Array.isArray(value)) throw new HttpError(400, "bad_json");
  return value as Record<string, unknown>;
}

export async function sendJSON(req: IncomingMessage, res: ServerResponse, status: number, value: unknown): Promise<void> {
  let data = Buffer.from(JSON.stringify(value));
  const headers: Record<string, string | number> = { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" };
  if (data.length > 1024 && String(req.headers["accept-encoding"] ?? "").includes("gzip")) {
    data = await compress(data);
    headers["content-encoding"] = "gzip";
  }
  headers["content-length"] = data.length;
  res.writeHead(status, headers).end(data);
}

export function string(body: Record<string, unknown>, key: string, max = 8192): string {
  const value = body[key];
  if (typeof value !== "string" || value === "" || value.length > max) throw new HttpError(400, "bad_request", `${key} 缺失或格式不对`);
  return value;
}

export function optionalString(body: Record<string, unknown>, key: string, max = 8192): string | undefined {
  return body[key] === undefined || body[key] === null ? undefined : string(body, key, max);
}

/** 限制同一个用户同时进行的请求数，免得一个人占满内存 */
export class Slots {
  private used = new Map<string, number>();
  private limit: number;
  constructor(limit: number) { this.limit = limit; }
  async run<T>(key: string, work: () => Promise<T> | T): Promise<T> {
    const n = this.used.get(key) ?? 0;
    if (n >= this.limit) throw new HttpError(429, "rate_limited");
    this.used.set(key, n + 1);
    try { return await work(); } finally {
      const left = this.used.get(key)! - 1;
      if (left) this.used.set(key, left); else this.used.delete(key);
    }
  }
}

/** 同一个 key 的工作排队，一个一个来 */
export class Lock {
  private last = new Map<string, Promise<unknown>>();
  async run<T>(key: string, work: () => Promise<T>): Promise<T> {
    const previous = this.last.get(key) ?? Promise.resolve();
    const mine = previous.then(work, work);
    this.last.set(key, mine);
    try { return await mine; } finally { if (this.last.get(key) === mine) this.last.delete(key); }
  }
}

/** 令牌桶限流，进程内计数 */
export class RateLimiter {
  private buckets = new Map<string, { tokens: number; at: number }>();
  private perMinute: number;
  constructor(perMinute: number) { this.perMinute = perMinute; }
  take(key: string, now = Date.now()): void {
    const bucket = this.buckets.get(key) ?? { tokens: this.perMinute, at: now };
    bucket.tokens = Math.min(this.perMinute, bucket.tokens + ((now - bucket.at) / 60_000) * this.perMinute);
    bucket.at = now;
    this.buckets.set(key, bucket);
    if (bucket.tokens < 1) throw new HttpError(429, "rate_limited");
    bucket.tokens -= 1;
  }
  sweep(now = Date.now()): void {
    for (const [key, bucket] of this.buckets) if (now - bucket.at > 60_000) this.buckets.delete(key);
  }
}
