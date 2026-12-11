import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import { checkGitLabMergeRequests } from "../integrations/gitlab-mr-check.mjs";

function makeMockFetch(baseUrl, handler) {
  return async (url, init) => {
    assert.equal(init?.headers?.["PRIVATE-TOKEN"], "test-token");
    assert.ok(url.startsWith(baseUrl), `unexpected host: ${url}`);
    const apiPath = url.slice(baseUrl.length);
    const body = handler(apiPath);
    if (body === null) {
      return { ok: false, status: 404, async json() { return { message: "Not found" }; } };
    }
    return { ok: true, status: 200, async json() { return body; } };
  };
}

test("detects created_by_me comments, failed pipelines, conflicts, ready-to-merge, and caches unchanged MRs", async () => {
  const requests = [];
  let mrList = [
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
      draft: true,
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
      head_pipeline: { status: "running" },
    },
    "12!145": {
      project_id: 12,
      iid: 145,
      references: { full: "corp/draft-repo!145" },
      detailed_merge_status: "mergeable",
      has_conflicts: false,
      draft: true,
      blocking_discussions_resolved: true,
      head_pipeline: { status: "success" },
    },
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
    "11!144": [
      {
        notes: [
          {
            system: false,
            resolvable: true,
            resolved: false,
            author: { id: 99, username: "jan", name: "Jan" },
            created_at: "2026-12-11T09:00:00Z",
          },
          {
            system: false,
            resolvable: true,
            resolved: false,
            author: { id: 1, username: "adam", name: "Adam" },
            created_at: "2026-12-11T09:30:00Z",
          },
        ],
      },
    ],
  };

  const baseUrl = "https://gitlab.corp.test";
  const fetchImpl = makeMockFetch(baseUrl, (url) => {
    requests.push(url);
    if (url === "/api/v4/user") return { id: 1, username: "adam" };
    if (url === "/api/v4/merge_requests?state=opened&scope=created_by_me&per_page=50") return mrList;
    const disc = /^\/api\/v4\/projects\/(\d+)\/merge_requests\/(\d+)\/discussions/.exec(url);
    if (disc) return discussionsMap[`${disc[1]}!${disc[2]}`] ?? [];
    const det = /^\/api\/v4\/projects\/(\d+)\/merge_requests\/(\d+)$/.exec(url);
    if (det) return detailsMap[`${det[1]}!${det[2]}`] ?? null;
    return null;
  });

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "gitlab-mr-test-"));
  const cacheFile = path.join(tmpDir, "cache.json");

  try {
    const first = await checkGitLabMergeRequests({ baseUrl, token: "test-token", cacheFile, fetchImpl });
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

    // Second poll with no MR updates must perform ONLY 1 list request (0 detail/user/discussion calls).
    const beforeSecond = requests.length;
    const second = await checkGitLabMergeRequests({ baseUrl, token: "test-token", cacheFile, fetchImpl });
    assert.deepEqual(second, first);
    assert.equal(requests.length - beforeSecond, 1);
    assert.equal(
      requests[beforeSecond],
      "/api/v4/merge_requests?state=opened&scope=created_by_me&per_page=50"
    );

    // MR 144 develops a conflict -> only MR 144 is refetched.
    mrList[2] = {
      ...mrList[2],
      updated_at: "2026-12-11T10:15:00Z",
      has_conflicts: true,
      detailed_merge_status: "conflict",
    };
    detailsMap["11!144"] = {
      ...detailsMap["11!144"],
      has_conflicts: true,
      detailed_merge_status: "conflict",
    };
    const beforeThird = requests.length;
    const third = await checkGitLabMergeRequests({ baseUrl, token: "test-token", cacheFile, fetchImpl });
    assert.equal(third.merge_requests.length, 3);
    assert.deepEqual(third.merge_requests[2], {
      project_id: 11,
      iid: 144,
      repo: "deploy",
      reasons: ["conflict"],
      detail: null,
      updated_at: "2026-12-11T10:15:00Z",
    });
    const thirdPaths = requests.slice(beforeThird);
    assert.equal(thirdPaths.filter((u) => u.includes("/merge_requests/142")).length, 0);
    assert.equal(thirdPaths.filter((u) => u.includes("/merge_requests/143")).length, 0);
    assert.equal(thirdPaths.filter((u) => u.includes("/merge_requests/144")).length, 2);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});
