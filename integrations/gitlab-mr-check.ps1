<#
.SYNOPSIS
Checks open GitLab Merge Requests created by the current user and outputs compact JSON
for Herdr Status Overlay (`hc exec --on <windows-machine> -- powershell.exe ...`).

.DESCRIPTION
- Uses only built-in PowerShell HTTP APIs (inherits Windows corporate CA trust store).
- Only checks MRs with `state=opened&scope=created_by_me`.
- Caches per-MR metadata locally so unchanged MRs require only 1 list request per poll.
- Auth: reads `$env:GITLAB_TOKEN` (or `-TokenEnv`), falling back to `glab config get token --host <host>`.
#>
[CmdletBinding()]
param(
    [string]$GitLabUrl = $env:GITLAB_URL,
    [string]$TokenEnv = "GITLAB_TOKEN",
    [string]$CacheFile = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

if ([string]::IsNullOrWhiteSpace($GitLabUrl)) {
    [Console]::Error.WriteLine("GitLab URL is required via -GitLabUrl or GITLAB_URL.")
    exit 2
}

$baseUrl = $GitLabUrl.TrimEnd("/")
try {
    $uri = [System.Uri]$baseUrl
} catch {
    [Console]::Error.WriteLine("Invalid GitLab URL: $GitLabUrl")
    exit 2
}

$token = [Environment]::GetEnvironmentVariable($TokenEnv)
if ([string]::IsNullOrWhiteSpace($token)) {
    $glab = Get-Command "glab" -ErrorAction SilentlyContinue
    if ($glab) {
        try {
            $glabToken = (& $glab.Source config get token --host $uri.Host 2>$null | Out-String).Trim()
            if (-not [string]::IsNullOrWhiteSpace($glabToken)) {
                $token = $glabToken
            }
        } catch {}
    }
}

if ([string]::IsNullOrWhiteSpace($token)) {
    [Console]::Error.WriteLine("No GitLab token found in env:$TokenEnv or glab config for $($uri.Host).")
    exit 3
}

if ([string]::IsNullOrWhiteSpace($CacheFile)) {
    $localAppData = $env:LOCALAPPDATA
    if ([string]::IsNullOrWhiteSpace($localAppData)) { $localAppData = [System.IO.Path]::GetTempPath() }
    $safeHost = ($uri.Host -replace '[^a-zA-Z0-9._-]', '_')
    $CacheFile = Join-Path $localAppData "herdr-gitlab-mr-$safeHost.json"
}

$headers = @{
    "PRIVATE-TOKEN" = $token
    "Accept"        = "application/json"
}

function Invoke-GitLabGet([string]$Path) {
    $url = "$baseUrl/api/v4$Path"
    return Invoke-RestMethod -Uri $url -Headers $headers -Method Get -TimeoutSec 15
}

function Get-RepoName($mr) {
    if ($mr.references -and $mr.references.full) {
        $full = [string]$mr.references.full
        $bang = $full.IndexOf("!")
        if ($bang -gt 0) {
            $projectPath = $full.Substring(0, $bang)
            $parts = $projectPath.Split("/")
            if ($parts.Length -gt 0 -and -not [string]::IsNullOrWhiteSpace($parts[$parts.Length - 1])) {
                return $parts[$parts.Length - 1]
            }
        }
    }
    if ($mr.web_url) {
        if ([string]$mr.web_url -match '/([^/]+)/-/merge_requests/\d+') {
            return $Matches[1]
        }
    }
    return "project-$($mr.project_id)"
}

function Get-ShortAuthor($note) {
    if ($note.author) {
        if (-not [string]::IsNullOrWhiteSpace($note.author.name)) { return [string]$note.author.name }
        if (-not [string]::IsNullOrWhiteSpace($note.author.username)) { return [string]$note.author.username }
    }
    return $null
}

# Load local cache (best-effort)
$cache = @{
    user_id  = $null
    username = $null
    entries  = @{}
}
if (Test-Path -LiteralPath $CacheFile) {
    try {
        $rawCache = Get-Content -LiteralPath $CacheFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($rawCache) {
            $cache.user_id = $rawCache.user_id
            $cache.username = $rawCache.username
            if ($rawCache.entries) {
                foreach ($prop in $rawCache.entries.PSObject.Properties) {
                    $cache.entries[$prop.Name] = $prop.Value
                }
            }
        }
    } catch {}
}

if ($null -eq $cache.user_id) {
    $me = Invoke-GitLabGet "/user"
    $cache.user_id = $me.id
    $cache.username = $me.username
}

$openMRs = @(Invoke-GitLabGet "/merge_requests?state=opened&scope=created_by_me&per_page=50")
$nextEntries = @{}
$results = New-Object System.Collections.Generic.List[object]

foreach ($mr in $openMRs) {
    $key = "$($mr.project_id)!$($mr.iid)"
    $isDraft = [bool]($mr.draft -or $mr.work_in_progress)
    $detailStatus = [string]$mr.detailed_merge_status
    $hasConflicts = [bool]$mr.has_conflicts
    $notesCount = if ($null -ne $mr.user_notes_count) { [int]$mr.user_notes_count } else { 0 }
    $updatedAt = [string]$mr.updated_at
    $sha = [string]$mr.sha
    $cacheKey = "$updatedAt|$notesCount|$detailStatus|$hasConflicts|$isDraft|$sha"

    $cached = $cache.entries[$key]
    $entryResult = $null
    if ($cached -and $cached.cache_key -eq $cacheKey) {
        $entryResult = $cached.result
        $nextEntries[$key] = $cached
    } else {
        $details = Invoke-GitLabGet "/projects/$($mr.project_id)/merge_requests/$($mr.iid)"
        $detailStatus = [string]$details.detailed_merge_status
        $hasConflicts = [bool]$details.has_conflicts
        $isDraft = [bool]($details.draft -or $details.work_in_progress)
        $blockingResolved = if ($null -ne $details.blocking_discussions_resolved) { [bool]$details.blocking_discussions_resolved } else { $true }
        $pipelineStatus = if ($details.head_pipeline) { [string]$details.head_pipeline.status } else { "" }

        $reasons = New-Object System.Collections.Generic.List[string]
        $commentAuthor = $null
        $unresolvedFromOther = $false
        $latestOtherNoteTime = $null
        $latestOtherNoteAuthor = $null
        $latestOwnNoteTime = $null

        if ($notesCount -gt 0 -or (-not $blockingResolved)) {
            $discussions = @(Invoke-GitLabGet "/projects/$($mr.project_id)/merge_requests/$($mr.iid)/discussions?per_page=100")
            foreach ($disc in $discussions) {
                $notes = @($disc.notes | Where-Object { -not [bool]$_.system })
                if ($notes.Count -eq 0) { continue }
                $lastNote = $notes[$notes.Count - 1]
                $lastIsMe = ($lastNote.author -and ($lastNote.author.id -eq $cache.user_id -or $lastNote.author.username -eq $cache.username))

                $hasUnresolved = $false
                foreach ($n in $notes) {
                    if ([bool]$n.resolvable -and (-not [bool]$n.resolved)) {
                        $hasUnresolved = $true
                        break
                    }
                }
                if ($hasUnresolved -and (-not $lastIsMe)) {
                    $unresolvedFromOther = $true
                    $commentAuthor = Get-ShortAuthor $lastNote
                }

                foreach ($n in $notes) {
                    $isMe = ($n.author -and ($n.author.id -eq $cache.user_id -or $n.author.username -eq $cache.username))
                    $ts = [string]$n.created_at
                    if ($isMe) {
                        if ($null -eq $latestOwnNoteTime -or $ts -gt $latestOwnNoteTime) { $latestOwnNoteTime = $ts }
                    } else {
                        if ($null -eq $latestOtherNoteTime -or $ts -gt $latestOtherNoteTime) {
                            $latestOtherNoteTime = $ts
                            $latestOtherNoteAuthor = Get-ShortAuthor $n
                        }
                    }
                }
            }
        }

        if ($detailStatus -eq "requested_changes") {
            $reasons.Add("changes_requested")
        }

        $hasNonThreadNewComment = ($detailStatus -ne "mergeable") -and ($null -ne $latestOtherNoteTime) -and ($null -eq $latestOwnNoteTime -or $latestOtherNoteTime -gt $latestOwnNoteTime)
        if ($unresolvedFromOther -or $hasNonThreadNewComment) {
            $reasons.Add("comment")
            if ([string]::IsNullOrWhiteSpace($commentAuthor)) { $commentAuthor = $latestOtherNoteAuthor }
        }

        if ($pipelineStatus -eq "failed") {
            $reasons.Add("pipeline_failed")
        }

        if ($hasConflicts -or $detailStatus -eq "conflict" -or $detailStatus -eq "need_rebase") {
            $reasons.Add("conflict")
        }

        if ($reasons.Count -eq 0 -and (-not $isDraft) -and (-not $hasConflicts) -and $blockingResolved) {
            $pipelineGreen = ($pipelineStatus -eq "success")
            $pipelineInFlight = ($pipelineStatus -eq "running" -or $pipelineStatus -eq "pending" -or $pipelineStatus -eq "created")
            if ($detailStatus -eq "mergeable" -and (-not $pipelineInFlight) -and ($pipelineGreen -or [string]::IsNullOrWhiteSpace($pipelineStatus))) {
                $reasons.Add("ready_to_merge")
            } elseif ([string]::IsNullOrWhiteSpace($detailStatus) -and $details.merge_status -eq "can_be_merged" -and $pipelineGreen) {
                try {
                    $approvals = Invoke-GitLabGet "/projects/$($mr.project_id)/merge_requests/$($mr.iid)/approvals"
                    if ($approvals -and [bool]$approvals.approved) {
                        $reasons.Add("ready_to_merge")
                    }
                } catch {}
            }
        }

        if ($reasons.Count -gt 0) {
            $entryResult = [ordered]@{
                project_id = [int]$mr.project_id
                iid        = [int]$mr.iid
                repo       = Get-RepoName $details
                reasons    = @($reasons)
                detail     = $commentAuthor
                updated_at = $updatedAt
            }
        }

        $nextEntries[$key] = @{
            cache_key = $cacheKey
            result    = $entryResult
        }
    }

    if ($null -ne $entryResult) {
        $results.Add($entryResult)
    }
}

$cache.entries = $nextEntries
try {
    $cacheDir = Split-Path -Parent $CacheFile
    if (-not [string]::IsNullOrWhiteSpace($cacheDir) -and (-not (Test-Path -LiteralPath $cacheDir))) {
        New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    }
    $cache | ConvertTo-Json -Depth 8 -Compress | Set-Content -LiteralPath $CacheFile -Encoding UTF8
} catch {}

$payload = [ordered]@{
    version        = 1
    merge_requests = @($results)
}
Write-Output ($payload | ConvertTo-Json -Depth 6 -Compress)
