#!/usr/bin/env node
/**
 * Checks open GitLab Merge Requests created by the current user (`scope=created_by_me`)
 * and outputs compact JSON for Herdr Status Overlay.
 *
 * Usage:
 *   node integrations/gitlab-mr-check.mjs --url https://gitlab.example.com [--cache /path/to/cache.json]
 *
 * Auth: reads GITLAB_TOKEN (or --token-env NAME), falling back to `glab config get token --host <host>`.
 */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";

const MAX_PAGES = 10;
const CACHE_TTL_MS = 5 * 60 * 1000;
const VOLATILE_PIPELINES = new Set([
  "running",
  "pending",
  "created",
  "failed",
  "waiting_for_resource",
  "preparing",
]);

function parseArgs(argv) {
  const opts = {
    url: process.env.GITLAB_URL ?? "",
    tokenEnv: "GITLAB_TOKEN",
    cacheFile: "",
  };
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--url" && argv[i + 1]) opts.url = argv[++i];
    else if (arg === "--token-env" && argv[i + 1]) opts.tokenEnv = argv[++i];
    else if (arg === "--cache" && argv[i + 1]) opts.cacheFile = argv[++i];
  }
  return opts;
}

function resolveToken(tokenEnv, host) {
  const fromEnv = process.env[tokenEnv]?.trim();
  if (fromEnv) return fromEnv;
  try {
    const out = execFileSync("glab", ["config", "get", "token", "--host", host], {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "ignore"],
      timeout: 5000,
    }).trim();
    if (out) return out;
  } catch {}
  return "";
}

function extractRepoName(mr) {
  const full = mr?.references?.full;
  if (typeof full === "string") {
    const bang = full.indexOf("!");
    if (bang > 0) {
      const part = full.slice(0, bang).split("/").pop();
      if (part) return part;
    }
  }
  if (typeof mr?.web_url === "string") {
    const match = /\/([^/]+)\/-\/merge_requests\/\d+/.exec(mr.web_url);
    if (match?.[1]) return match[1];
  }
  return `project-${mr.project_id}`;
}

function shortAuthor(note) {
  const name = note?.author?.name?.trim();
  if (name) return name;
  const username = note?.author?.username?.trim();
  if (username) return username;
  return null;
}

function parseTimestamp(value) {
  if (typeof value !== "string" || !value) return null;
  const ms = Date.parse(value);
  return Number.isFinite(ms) ? ms : null;
}

function saveCache(cacheFile, cache) {
  if (!cacheFile) return;
  try {
    fs.mkdirSync(path.dirname(cacheFile), { recursive: true });
    fs.writeFileSync(cacheFile, JSON.stringify(cache), "utf8");
  } catch {}
}

async function gitlabRequest(baseUrl, token, apiPath, fetchImpl = fetch) {
  const res = await fetchImpl(`${baseUrl}/api/v4${apiPath}`, {
    headers: {
      "PRIVATE-TOKEN": token,
      Accept: "application/json",
    },
    redirect: "error",
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) {
    throw new Error(`GitLab API ${apiPath} returned HTTP ${res.status}`);
  }
  const nextPage = res.headers?.get?.("x-next-page")?.trim() ?? "";
  return { data: await res.json(), nextPage };
}

async function gitlabGet(baseUrl, token, apiPath, fetchImpl = fetch) {
  const { data } = await gitlabRequest(baseUrl, token, apiPath, fetchImpl);
  return data;
}

async function gitlabGetAllPages(baseUrl, token, apiPathWithQuery, fetchImpl = fetch) {
  const items = [];
  let page = "1";
  for (let i = 0; i < MAX_PAGES; i++) {
    const sep = apiPathWithQuery.includes("?") ? "&" : "?";
    const { data, nextPage } = await gitlabRequest(
      baseUrl,
      token,
      `${apiPathWithQuery}${sep}page=${encodeURIComponent(page)}`,
      fetchImpl
    );
    if (Array.isArray(data)) items.push(...data);
    if (!nextPage) return items;
    page = nextPage;
  }
  throw new Error(`GitLab API pagination exceeded ${MAX_PAGES} pages for ${apiPathWithQuery}`);
}

export async function checkGitLabMergeRequests({
  baseUrl,
  token,
  cacheFile,
  fetchImpl = fetch,
  now = () => Date.now(),
}) {
  let parsedUrl;
  try {
    parsedUrl = new URL(baseUrl);
  } catch {
    throw new Error(`Invalid GitLab URL: ${baseUrl}`);
  }
  if (parsedUrl.protocol !== "https:") {
    throw new Error("GitLab URL must use https:// to protect PRIVATE-TOKEN.");
  }

  const trimmedBase = baseUrl.replace(/\/+$/, "");
  const nowMs = now();
  let cache = { user_id: null, username: null, entries: {} };
  if (cacheFile && fs.existsSync(cacheFile)) {
    try {
      const parsed = JSON.parse(fs.readFileSync(cacheFile, "utf8"));
      if (parsed && typeof parsed === "object") {
        cache = {
          user_id: parsed.user_id ?? null,
          username: parsed.username ?? null,
          entries: parsed.entries && typeof parsed.entries === "object" ? parsed.entries : {},
        };
      }
    } catch {}
  }

  if (cache.user_id == null) {
    const me = await gitlabGet(trimmedBase, token, "/user", fetchImpl);
    cache.user_id = me.id;
    cache.username = me.username;
  }

  const openMRs = await gitlabGetAllPages(
    trimmedBase,
    token,
    "/merge_requests?state=opened&scope=created_by_me&per_page=50",
    fetchImpl
  );
  const nextEntries = {};
  const results = [];

  for (const mr of openMRs) {
    const key = `${mr.project_id}!${mr.iid}`;
    const isDraft = Boolean(mr.draft || mr.work_in_progress);
    const detailStatus = String(mr.detailed_merge_status ?? "");
    const hasConflicts = Boolean(mr.has_conflicts);
    const notesCount = Number(mr.user_notes_count ?? 0);
    const updatedAt = String(mr.updated_at ?? "");
    const sha = String(mr.sha ?? "");
    const cacheKey = `${updatedAt}|${notesCount}|${detailStatus}|${hasConflicts}|${isDraft}|${sha}`;

    const cached = cache.entries[key];
    const cacheAge = cached && typeof cached.checked_at === "number" ? nowMs - cached.checked_at : Infinity;
    const canReuseCache = Boolean(
      cached &&
        cached.cache_key === cacheKey &&
        cacheAge >= 0 &&
        cacheAge < CACHE_TTL_MS &&
        !VOLATILE_PIPELINES.has(String(cached.pipeline_status ?? ""))
    );

    let entryResult = null;
    if (canReuseCache) {
      entryResult = cached.result ?? null;
      nextEntries[key] = cached;
    } else {
      const details = await gitlabGet(
        trimmedBase,
        token,
        `/projects/${mr.project_id}/merge_requests/${mr.iid}`,
        fetchImpl
      );
      const dStatus = String(details.detailed_merge_status ?? "");
      const dConflicts = Boolean(details.has_conflicts);
      const dDraft = Boolean(details.draft || details.work_in_progress);
      const blockingResolved = details.blocking_discussions_resolved !== false;
      const pipelineStatus = String(details.head_pipeline?.status ?? "");

      const reasons = [];
      let commentAuthor = null;
      let unresolvedFromOther = false;
      let latestOtherNonResolvableTime = null;
      let latestOtherNonResolvableAuthor = null;
      let latestOwnNoteTime = null;

      if (notesCount > 0 || !blockingResolved) {
        const discussions = await gitlabGetAllPages(
          trimmedBase,
          token,
          `/projects/${mr.project_id}/merge_requests/${mr.iid}/discussions?per_page=100`,
          fetchImpl
        );
        for (const disc of discussions) {
          const notes = (disc.notes ?? []).filter((n) => !n.system);
          if (notes.length === 0) continue;
          const lastNote = notes[notes.length - 1];
          const lastIsMe = Boolean(
            lastNote.author &&
              (lastNote.author.id === cache.user_id || lastNote.author.username === cache.username)
          );
          const hasUnresolved = notes.some((n) => n.resolvable && !n.resolved);
          if (hasUnresolved && !lastIsMe) {
            unresolvedFromOther = true;
            commentAuthor = shortAuthor(lastNote);
          }
          for (const n of notes) {
            const isMe = Boolean(
              n.author && (n.author.id === cache.user_id || n.author.username === cache.username)
            );
            const ts = parseTimestamp(n.created_at);
            if (ts === null) continue;
            if (isMe) {
              if (latestOwnNoteTime === null || ts > latestOwnNoteTime) latestOwnNoteTime = ts;
            } else if (!n.resolvable) {
              if (latestOtherNonResolvableTime === null || ts > latestOtherNonResolvableTime) {
                latestOtherNonResolvableTime = ts;
                latestOtherNonResolvableAuthor = shortAuthor(n);
              }
            }
          }
        }
      }

      if (dStatus === "requested_changes") reasons.push("changes_requested");

      const hasNonThreadNewComment =
        dStatus !== "mergeable" &&
        latestOtherNonResolvableTime !== null &&
        (latestOwnNoteTime === null || latestOtherNonResolvableTime > latestOwnNoteTime);
      if (unresolvedFromOther || hasNonThreadNewComment) {
        reasons.push("comment");
        if (!commentAuthor) commentAuthor = latestOtherNonResolvableAuthor;
      }

      if (pipelineStatus === "failed") reasons.push("pipeline_failed");
      if (dConflicts || dStatus === "conflict" || dStatus === "need_rebase") reasons.push("conflict");

      if (reasons.length === 0 && !dDraft && !dConflicts && blockingResolved) {
        const pipelineGreen = pipelineStatus === "success";
        const canMerge =
          dStatus === "mergeable" || (dStatus === "" && details.merge_status === "can_be_merged");
        if (canMerge && pipelineGreen) {
          try {
            const approvals = await gitlabGet(
              trimmedBase,
              token,
              `/projects/${mr.project_id}/merge_requests/${mr.iid}/approvals`,
              fetchImpl
            );
            if (approvals?.approved && Array.isArray(approvals.approved_by) && approvals.approved_by.length > 0) {
              reasons.push("ready_to_merge");
            }
          } catch {}
        }
      }

      if (reasons.length > 0) {
        entryResult = {
          project_id: Number(mr.project_id),
          iid: Number(mr.iid),
          repo: extractRepoName(details),
          reasons,
          detail: commentAuthor,
          updated_at: updatedAt,
        };
      }
      const entryObj = {
        cache_key: cacheKey,
        checked_at: nowMs,
        pipeline_status: pipelineStatus,
        result: entryResult,
      };
      nextEntries[key] = entryObj;
      cache.entries[key] = entryObj;
      saveCache(cacheFile, cache);
    }

    if (entryResult) results.push(entryResult);
  }

  cache.entries = nextEntries;
  saveCache(cacheFile, cache);

  return { version: 1, merge_requests: results };
}

export function isMainModule(metaUrl, argv1) {
  if (!argv1) return false;
  try {
    return metaUrl === pathToFileURL(path.resolve(argv1)).href;
  } catch {
    return false;
  }
}

if (isMainModule(import.meta.url, process.argv[1])) {
  const opts = parseArgs(process.argv.slice(2));
  if (!opts.url) {
    console.error("GitLab URL is required via --url or GITLAB_URL.");
    process.exit(2);
  }
  let parsedUrl;
  try {
    parsedUrl = new URL(opts.url);
  } catch {
    console.error(`Invalid GitLab URL: ${opts.url}`);
    process.exit(2);
  }
  if (parsedUrl.protocol !== "https:") {
    console.error("GitLab URL must use https:// to protect PRIVATE-TOKEN.");
    process.exit(2);
  }
  const token = resolveToken(opts.tokenEnv, parsedUrl.host);
  if (!token) {
    console.error(`No GitLab token found in ${opts.tokenEnv} or glab config for ${parsedUrl.host}.`);
    process.exit(3);
  }
  const safeHost = parsedUrl.host.replace(/[^a-zA-Z0-9._-]/g, "_");
  const defaultDir = process.env.LOCALAPPDATA || os.tmpdir();
  const cacheFile = opts.cacheFile || path.join(defaultDir, `herdr-gitlab-mr-${safeHost}.json`);

  checkGitLabMergeRequests({ baseUrl: opts.url, token, cacheFile })
    .then((payload) => {
      process.stdout.write(`${JSON.stringify(payload)}\n`);
    })
    .catch((err) => {
      console.error(err?.message || String(err));
      process.exit(1);
    });
}
