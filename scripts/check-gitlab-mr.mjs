import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { pathToFileURL } from "node:url";
import { checkGitLabMergeRequests, isMainModule } from "../integrations/gitlab-mr-check.mjs";

function makeMockFetch(baseUrl, handler) {
  return async (url, init) => {
    assert.equal(init?.headers?.["PRIVATE-TOKEN"], "test-token");
    assert.equal(init?.redirect, "error");
    assert.ok(url.startsWith(baseUrl), `unexpected host: ${url}`);
    const apiPath = url.slice(baseUrl.length);
    const result = handler(apiPath);
    if (result === null) {
      return { ok: false, status: 404, headers: new Headers(), async json() { return { message: "Not found" }; } };
    }
    const body = result && typeof result === "object" && "body" in result ? result.body : result;
    const headers = new Headers(result?.headers ?? {});
    return { ok: true, status: 200, headers, async json() { return body; } };
  };
}

test("rejects non-HTTPS URLs and supports pathToFileURL entrypoint detection", async () => {
  await assert.rejects(
    () => checkGitLabMergeRequests({ baseUrl: "http://gitlab.corp.test", token: "test-token" }),
    /must use https:\/\//
  );
  const spacedPath = "/tmp/my folder/gitlab-mr-check.mjs";
  assert.equal(isMainModule(pathToFileURL(spacedPath).href, spacedPath), true);
  assert.equal(isMainModule(pathToFileURL(spacedPath).href, "/tmp/other.mjs"), false);
});

test("handles created_by_me pagination, approvals, resolved threads, volatile pipelines, and caching", async () => {
  const requests = [];
  let currentNow = 1_700_000_000_000;

  let page1MRs = [
    {
      project_id: 10,
      iid: 142,
      updated_at: "2026-12-11T10:00:00Z",
      user_notes_count: 2,
      detailed_merge_status: "discussions_not_resolved",
      has_conflicts: false,
      draft: false,
      sha: "aaa",
    },
    {
      project_id: 10,
      iid: 143,
      updated_at: "2026-12-11T10:01:00Z",
      user_notes_count: 0,
      detailed_merge_status: "mergeable",
      has_conflicts: false,
      draft: false,
      sha: "bbb",
    },
  ];

  let page2MRs = [
    {
      project_id: 11,
      iid: 144,
      updated_at: "2026-12-11T10:02:00Z",
      user_notes_count: 1,
      detailed_merge_status: "not_approved",
      has_conflicts: false,
      draft: false,
      sha: "ccc",
    },
    {
      project_id: 12,
      iid: 145,
      updated_at: "2026-12-11T10:03:00Z",
      user_notes_count: 0,
      detailed_merge_status: "mergeable",
      has_conflicts: false,
      draft: false,
      sha: "ddd",
    },
  ];

  const detailsMap = {
    "10!142": {
      project_id: 10,
      iid: 142,
      references: { full: "corp/backend/payments-api!142" },
      detailed_merge_status: "discussions_not_resolved",
      has_conflicts: false,
      draft: false,
      blocking_discussions_resolved: false,
      head_pipeline: { status: "failed" },
    },
    "10!143": {
      project_id: 10,
      iid: 143,
      web_url: "https://gitlab.corp/corp/web-app/-/merge_requests/143",
      detailed_merge_status: "mergeable",
      has_conflicts: false,
      draft: false,
      blocking_discussions_resolved: true,
      head_pipeline: { status: "success" },
    },
    "11!144": {
      project_id: 11,
      iid: 144,
      references: { full: "corp/infra/deploy!144" },
      detailed_merge_status: "not_approved",
      has_conflicts: false,
      draft: false,
      blocking_discussions_resolved: true,
      head_pipeline: { status: "success" },
    },
    // Mergeable with green pipeline, but 0 approvals (repo has 0 required approvals) -> NOT ready_to_merge
    "12!145": {
      project_id: 12,
      iid: 145,
      references: { full: "corp/no-approvals!145" },
      detailed_merge_status: "mergeable",
      has_conflicts: false,
      draft: false,
      blocking_discussions_resolved: true,
      head_pipeline: { status: "success" },
    },
  };

  const approvalsMap = {
    "10!143": { approved: true, approved_by: [{ user: { id: 99 } }] },
    "12!145": { approved: true, approved_by: [] },
  };

  const discussionsMap = {
    "10!142": [
      {
        notes: [
          { system: true, author: { id: 99, username: "jan" }, created_at: "2026-12-11T09:50:00Z" },
          {
            system: false,
            resolvable: true,
            resolved: false,
            author: { id: 99, username: "jan", name: "Jan" },
            created_at: "2026-12-11T09:59:00Z",
          },
        ],
      },
    ],
    // Resolved review thread without author reply must NOT trigger a false comment alert.
    "11!144": [
      {
        notes: [
          {
            system: false,
            resolvable: true,
            resolved: true,
            author: { id: 99, username: "jan", name: "Jan" },
            created_at: "2026-12-11T09:00:00Z",
          },
        ],
      },
    ],
  };

  const baseUrl = "https://gitlab.corp.test";
  const fetchImpl = makeMockFetch(baseUrl, (url) => {
    requests.push(url);
    if (url === "/api/v4/user") return { id: 1, username: "adam" };
    if (url === "/api/v4/merge_requests?state=opened&scope=created_by_me&per_page=50&page=1") {
      return { body: page1MRs, headers: { "X-Next-Page": "2" } };
    }
    if (url === "/api/v4/merge_requests?state=opened&scope=created_by_me&per_page=50&page=2") {
      return { body: page2MRs };
    }
    const app = /^\/api\/v4\/projects\/(\d+)\/merge_requests\/(\d+)\/approvals$/.exec(url);
    if (app) return approvalsMap[`${app[1]}!${app[2]}`] ?? { approved: false, approved_by: [] };
    const disc = /^\/api\/v4\/projects\/(\d+)\/merge_requests\/(\d+)\/discussions/.exec(url);
    if (disc) return discussionsMap[`${disc[1]}!${disc[2]}`] ?? [];
    const det = /^\/api\/v4\/projects\/(\d+)\/merge_requests\/(\d+)$/.exec(url);
    if (det) return detailsMap[`${det[1]}!${det[2]}`] ?? null;
    return null;
  });

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "gitlab-mr-test-"));
  const cacheFile = path.join(tmpDir, "cache.json");

  try {
    const first = await checkGitLabMergeRequests({
      baseUrl,
      token: "test-token",
      cacheFile,
      fetchImpl,
      now: () => currentNow,
    });
    assert.equal(first.version, 1);
    assert.deepEqual(first.merge_requests, [
      {
        project_id: 10,
        iid: 142,
        repo: "payments-api",
        reasons: ["comment", "pipeline_failed"],
        detail: "Jan",
        updated_at: "2026-12-11T10:00:00Z",
      },
      {
        project_id: 10,
        iid: 143,
        repo: "web-app",
        reasons: ["ready_to_merge"],
        detail: null,
        updated_at: "2026-12-11T10:01:00Z",
      },
    ]);

    // Same-SHA pipeline retry succeeds on 10!142 WITHOUT changing list fields:
    // volatile pipeline status (`failed`) forces re-check of 10!142 while 143/144/145 stay cached!
    detailsMap["10!142"] = { ...detailsMap["10!142"], head_pipeline: { status: "success" } };
    currentNow += 60_000;
    const beforeSecond = requests.length;
    const second = await checkGitLabMergeRequests({
      baseUrl,
      token: "test-token",
      cacheFile,
      fetchImpl,
      now: () => currentNow,
    });
    assert.deepEqual(second.merge_requests[0].reasons, ["comment"]);
    const secondPaths = requests.slice(beforeSecond);
    assert.equal(secondPaths.filter((u) => u.includes("/merge_requests/142")).length, 2);
    assert.equal(secondPaths.filter((u) => u.includes("/merge_requests/143")).length, 0);
    assert.equal(secondPaths.filter((u) => u.includes("/merge_requests/144")).length, 0);
    assert.equal(secondPaths.filter((u) => u.includes("/merge_requests/145")).length, 0);

    // Third poll (now all pipelines are settled `success`, within 5m TTL): ONLY the 2 list pages!
    currentNow += 60_000;
    const beforeThird = requests.length;
    const third = await checkGitLabMergeRequests({
      baseUrl,
      token: "test-token",
      cacheFile,
      fetchImpl,
      now: () => currentNow,
    });
    assert.deepEqual(third, second);
    assert.equal(requests.length - beforeThird, 2);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});
