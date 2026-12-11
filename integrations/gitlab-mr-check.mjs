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

async function gitlabGet(baseUrl, token, apiPath, fetchImpl = fetch) {
  const res = await fetchImpl(`${baseUrl}/api/v4${apiPath}`, {
    headers: {
      "PRIVATE-TOKEN": token,
      Accept: "application/json",
    },
    signal: AbortSignal.timeout(15_000),
  });
  if (!res.ok) {
    throw new Error(`GitLab API ${apiPath} returned HTTP ${res.status}`);
  }
  return res.json();
}

export async function checkGitLabMergeRequests({ baseUrl, token, cacheFile, fetchImpl = fetch }) {
  const trimmedBase = baseUrl.replace(/\/+$/, "");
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

  const openMRs = await gitlabGet(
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
    let entryResult = null;
    if (cached && cached.cache_key === cacheKey) {
      entryResult = cached.result ?? null;
      nextEntries[key] = cached;
    } else {
      const details = await gitlabGet(trimmedBase, token, `/projects/${mr.project_id}/merge_requests/${mr.iid}`, fetchImpl);
      const dStatus = String(details.detailed_merge_status ?? "");
      const dConflicts = Boolean(details.has_conflicts);
      const dDraft = Boolean(details.draft || details.work_in_progress);
      const blockingResolved = details.blocking_discussions_resolved !== false;
      const pipelineStatus = String(details.head_pipeline?.status ?? "");

      const reasons = [];
      let commentAuthor = null;
      let unresolvedFromOther = false;
      let latestOtherNoteTime = null;
      let latestOtherNoteAuthor = null;
      let latestOwnNoteTime = null;

      if (notesCount > 0 || !blockingResolved) {
        const discussions = await gitlabGet(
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
            const ts = String(n.created_at ?? "");
            if (isMe) {
              if (!latestOwnNoteTime || ts > latestOwnNoteTime) latestOwnNoteTime = ts;
            } else if (!latestOtherNoteTime || ts > latestOtherNoteTime) {
              latestOtherNoteTime = ts;
              latestOtherNoteAuthor = shortAuthor(n);
            }
          }
        }
      }

      if (dStatus === "requested_changes") reasons.push("changes_requested");

      const hasNonThreadNewComment =
        dStatus !== "mergeable" &&
        latestOtherNoteTime !== null &&
        (latestOwnNoteTime === null || latestOtherNoteTime > latestOwnNoteTime);
      if (unresolvedFromOther || hasNonThreadNewComment) {
        reasons.push("comment");
        if (!commentAuthor) commentAuthor = latestOtherNoteAuthor;
      }

      if (pipelineStatus === "failed") reasons.push("pipeline_failed");
      if (dConflicts || dStatus === "conflict" || dStatus === "need_rebase") reasons.push("conflict");

      if (reasons.length === 0 && !dDraft && !dConflicts && blockingResolved) {
        const pipelineGreen = pipelineStatus === "success";
        const pipelineInFlight =
          pipelineStatus === "running" || pipelineStatus === "pending" || pipelineStatus === "created";
        if (dStatus === "mergeable" && !pipelineInFlight && (pipelineGreen || pipelineStatus === "")) {
          reasons.push("ready_to_merge");
        } else if (dStatus === "" && details.merge_status === "can_be_merged" && pipelineGreen) {
          try {
            const approvals = await gitlabGet(
              trimmedBase,
              token,
              `/projects/${mr.project_id}/merge_requests/${mr.iid}/approvals`,
              fetchImpl
            );
            if (approvals?.approved) reasons.push("ready_to_merge");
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
      nextEntries[key] = { cache_key: cacheKey, result: entryResult };
    }

    if (entryResult) results.push(entryResult);
  }

  cache.entries = nextEntries;
  if (cacheFile) {
    try {
      fs.mkdirSync(path.dirname(cacheFile), { recursive: true });
      fs.writeFileSync(cacheFile, JSON.stringify(cache), "utf8");
    } catch {}
  }

  return { version: 1, merge_requests: results };
}

if (import.meta.url === `file://${process.argv[1]}`) {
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
