<#
.SYNOPSIS
Checks GitLab Merge Requests created by the current user and outputs compact JSON
for Herdr Status Overlay (`hc exec --on <windows-machine> -- powershell.exe ...`).

.DESCRIPTION
- Uses only built-in PowerShell HTTP APIs (inherits Windows corporate CA trust store).
- Requires HTTPS and disables redirects so PRIVATE-TOKEN is never sent off-origin.
- Checks open MRs and confirms the final state of previously open MRs that disappear.
- Caches per-MR metadata locally (with checkpoint saves and volatile-pipeline / TTL refresh).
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

$script:MaxPages = 10
$script:CacheTtlMs = 300000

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

if ($uri.Scheme -ne "https") {
    [Console]::Error.WriteLine("GitLab URL must use https:// to protect PRIVATE-TOKEN.")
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

function Invoke-GitLabRequest([string]$Path) {
    $url = "$baseUrl/api/v4$Path"
    $params = @{
        Uri                = $url
        Headers            = $headers
        Method             = "Get"
        TimeoutSec         = 15
        MaximumRedirection = 0
    }
    if ($PSVersionTable.PSVersion.Major -lt 6) {
        $params["UseBasicParsing"] = $true
    }
    $response = Invoke-WebRequest @params
    $status = [int]$response.StatusCode
    if ($status -lt 200 -or $status -ge 300) {
        throw "GitLab API $Path returned HTTP $status"
    }
    $nextPage = ""
    if ($response.Headers -and $response.Headers["X-Next-Page"]) {
        $rawNext = $response.Headers["X-Next-Page"]
        if ($rawNext -is [Array]) { $nextPage = [string]$rawNext[0] } else { $nextPage = [string]$rawNext }
        $nextPage = $nextPage.Trim()
    }
    $data = $null
    if (-not [string]::IsNullOrWhiteSpace($response.Content)) {
        $data = ConvertFrom-Json -InputObject $response.Content
    }
    return @{
        Data     = $data
        NextPage = $nextPage
    }
}

function ConvertTo-FlatArray($Value) {
    $list = New-Object 'System.Collections.Generic.List[object]'
    if ($null -eq $Value) { return ,($list.ToArray()) }
    if ($Value -is [string] -or $Value -is [System.Collections.IDictionary]) {
        $list.Add($Value)
        return ,($list.ToArray())
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        foreach ($item in $Value) {
            if ($null -ne $item) { $list.Add($item) }
        }
        return ,($list.ToArray())
    }
    $list.Add($Value)
    return ,($list.ToArray())
}

function Invoke-GitLabGet([string]$Path) {
    $res = Invoke-GitLabRequest $Path
    return $res.Data
}

function Invoke-GitLabGetAllPages([string]$PathWithQuery) {
    $all = New-Object 'System.Collections.Generic.List[object]'
    $page = "1"
    for ($i = 0; $i -lt $script:MaxPages; $i++) {
        $sep = if ($PathWithQuery.Contains("?")) { "&" } else { "?" }
        $res = Invoke-GitLabRequest "$PathWithQuery${sep}page=$page"
        foreach ($item in (ConvertTo-FlatArray $res.Data)) {
            $all.Add($item)
        }
        if ([string]::IsNullOrWhiteSpace($res.NextPage)) {
            return ,($all.ToArray())
        }
        $page = $res.NextPage
    }
    throw "GitLab API pagination exceeded $($script:MaxPages) pages for $PathWithQuery"
}

function ConvertTo-DateOffset($Value) {
    if ($null -eq $Value) { return $null }
    if ($Value -is [DateTimeOffset]) { return $Value.ToUniversalTime() }
    if ($Value -is [DateTime]) {
        $dt = if ($Value.Kind -eq [DateTimeKind]::Unspecified) {
            [DateTime]::SpecifyKind($Value, [DateTimeKind]::Utc)
        } else {
            $Value.ToUniversalTime()
        }
        return [DateTimeOffset]$dt
    }
    $text = [string]$Value
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    try {
        return [DateTimeOffset]::Parse(
            $text,
            [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
        )
    } catch {
        return $null
    }
}

function Format-IsoTimestamp($Value) {
    $dto = ConvertTo-DateOffset $Value
    if ($null -ne $dto) { return $dto.ToString("yyyy-MM-ddTHH:mm:ssZ", [System.Globalization.CultureInfo]::InvariantCulture) }
    if ($null -eq $Value) { return "" }
    return [string]$Value
}

function Format-IsoTimestampPrecise($Value) {
    $dto = ConvertTo-DateOffset $Value
    if ($null -ne $dto) { return $dto.ToString("yyyy-MM-ddTHH:mm:ss.fffZ", [System.Globalization.CultureInfo]::InvariantCulture) }
    if ($null -eq $Value) { return "" }
    return [string]$Value
}

function Get-NoteActivityTime($note) {
    $created = ConvertTo-DateOffset $note.created_at
    $updated = ConvertTo-DateOffset $note.updated_at
    if ($null -ne $updated -and ($null -eq $created -or $updated -gt $created)) {
        return $updated
    }
    return $created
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

function Test-IsCurrentUser($note, $cacheObj) {
    if ($null -eq $note -or $null -eq $note.author) { return $false }
    if ($null -ne $cacheObj.user_id -and $null -ne $note.author.id) {
        $meId = [string]$cacheObj.user_id
        $authorId = [string]$note.author.id
        if (-not [string]::IsNullOrWhiteSpace($meId) -and $authorId -eq $meId) {
            return $true
        }
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$cacheObj.username) -and -not [string]::IsNullOrWhiteSpace([string]$note.author.username)) {
        if ([string]$note.author.username -ieq [string]$cacheObj.username) {
            return $true
        }
    }
    return $false
}

function Save-CacheFile($CacheObj, [string]$Path) {
    try {
        $cacheDir = Split-Path -Parent $Path
        if (-not [string]::IsNullOrWhiteSpace($cacheDir) -and (-not (Test-Path -LiteralPath $cacheDir))) {
            New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
        }
        $CacheObj | ConvertTo-Json -Depth 8 -Compress | Set-Content -LiteralPath $Path -Encoding UTF8
    } catch {}
}

$nowMs = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()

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

$me = Invoke-GitLabGet "/user"
if ($cache.user_id -ne $me.id -or $cache.username -ne $me.username) {
    $cache.user_id = $me.id
    $cache.username = $me.username
    $cache.entries = @{}
}

$openMRs = Invoke-GitLabGetAllPages "/merge_requests?state=opened&scope=created_by_me&per_page=50"
$nextEntries = @{}
$results = New-Object 'System.Collections.Generic.List[object]'
$volatilePipelines = @("running", "pending", "created", "failed", "waiting_for_resource", "preparing")

foreach ($mr in $openMRs) {
    $key = "$($mr.project_id)!$($mr.iid)"
    $isDraft = [bool]($mr.draft -or $mr.work_in_progress)
    $detailStatus = [string]$mr.detailed_merge_status
    $hasConflicts = [bool]$mr.has_conflicts
    $notesCount = if ($null -ne $mr.user_notes_count) { [int]$mr.user_notes_count } else { 0 }
    $updatedAt = Format-IsoTimestamp $mr.updated_at
    $sha = [string]$mr.sha
    $cacheKey = "v4|$updatedAt|$notesCount|$detailStatus|$hasConflicts|$isDraft|$sha"

    $cached = $cache.entries[$key]
    $canReuseCache = $false
    if ($cached -and $cached.cache_key -eq $cacheKey -and $null -ne $cached.checked_at) {
        $ageMs = $nowMs - [int64]$cached.checked_at
        $cachedPipe = [string]$cached.pipeline_status
        if ($ageMs -ge 0 -and $ageMs -lt $script:CacheTtlMs -and (-not ($volatilePipelines -contains $cachedPipe))) {
            $canReuseCache = $true
        }
    }

    $entryResult = $null
    if ($canReuseCache) {
        $entryResult = $cached.result
        $nextEntries[$key] = $cached
    } else {
        $prevSuppressed = New-Object 'System.Collections.Generic.HashSet[string]'
        if ($cached -and $cached.suppressed_note_tokens) {
            foreach ($st in (ConvertTo-FlatArray $cached.suppressed_note_tokens)) {
                $s = [string]$st
                if (-not [string]::IsNullOrWhiteSpace($s)) { [void]$prevSuppressed.Add($s) }
            }
        }
        $nextSuppressed = New-Object 'System.Collections.Generic.HashSet[string]'

        $details = Invoke-GitLabGet "/projects/$($mr.project_id)/merge_requests/$($mr.iid)"
        $detailStatus = [string]$details.detailed_merge_status
        $hasConflicts = [bool]$details.has_conflicts
        $isDraft = [bool]($details.draft -or $details.work_in_progress)
        $blockingResolved = if ($null -ne $details.blocking_discussions_resolved) { [bool]$details.blocking_discussions_resolved } else { $true }
        $pipelineStatus = if ($details.head_pipeline) { [string]$details.head_pipeline.status } else { "" }

        $reasons = New-Object 'System.Collections.Generic.List[string]'
        $commentAuthor = $null
        $latestCommentTime = $null
        $unresolvedFromOther = $false
        $latestOwnNoteTime = $null
        $commentTokenItems = New-Object 'System.Collections.Generic.List[object]'
        $nonResolvableOtherNotes = New-Object 'System.Collections.Generic.List[object]'

        if ($notesCount -gt 0 -or (-not $blockingResolved)) {
            $discussions = Invoke-GitLabGetAllPages "/projects/$($mr.project_id)/merge_requests/$($mr.iid)/discussions?per_page=100"
            foreach ($disc in $discussions) {
                $discNotes = ConvertTo-FlatArray $disc.notes
                $notes = New-Object 'System.Collections.Generic.List[object]'
                foreach ($n in $discNotes) {
                    if (-not [bool]$n.system) { $notes.Add($n) }
                }
                if ($notes.Count -eq 0) { continue }

                $lastNote = $null
                $lastNoteTs = [int64]::MinValue
                $lastNoteId = [int64]::MinValue
                foreach ($n in $notes) {
                    $c = ConvertTo-DateOffset $n.created_at
                    $cTs = if ($null -ne $c) { $c.ToUnixTimeMilliseconds() } else { [int64]0 }
                    $nId = [int64]0
                    if ($null -ne $n.id) { [void][int64]::TryParse([string]$n.id, [ref]$nId) }
                    if ($null -eq $lastNote -or $cTs -gt $lastNoteTs -or ($cTs -eq $lastNoteTs -and $nId -ge $lastNoteId)) {
                        $lastNote = $n
                        $lastNoteTs = $cTs
                        $lastNoteId = $nId
                    }
                }
                $lastIsMe = Test-IsCurrentUser $lastNote $cache

                $hasUnresolved = $false
                foreach ($n in $notes) {
                    if ([bool]$n.resolvable -and (-not [bool]$n.resolved)) {
                        $hasUnresolved = $true
                        break
                    }
                }
                if ($hasUnresolved -and (-not $lastIsMe)) {
                    $unresolvedFromOther = $true
                    $lastActivity = Get-NoteActivityTime $lastNote
                    if ($null -eq $commentAuthor -or ($null -ne $lastActivity -and ($null -eq $latestCommentTime -or $lastActivity -gt $latestCommentTime))) {
                        $latestCommentTime = $lastActivity
                        $authorName = Get-ShortAuthor $lastNote
                        if (-not [string]::IsNullOrWhiteSpace($authorName)) {
                            $commentAuthor = $authorName
                        }
                    }
                    foreach ($n in $notes) {
                        if (Test-IsCurrentUser $n $cache) { continue }
                        $noteActivity = Get-NoteActivityTime $n
                        $noteStamp = Format-IsoTimestampPrecise $noteActivity
                        $noteId = if ($null -ne $n.id) { [string]$n.id } else { "" }
                        if (-not [string]::IsNullOrWhiteSpace($noteId) -or -not [string]::IsNullOrWhiteSpace($noteStamp)) {
                            $commentTokenItems.Add([pscustomobject]@{
                                token  = "t:${noteId}:${noteStamp}"
                                ts     = if ($null -ne $noteActivity) { $noteActivity.ToUnixTimeMilliseconds() } else { [int64]0 }
                                author = Get-ShortAuthor $n
                            })
                        }
                    }
                }

                foreach ($n in $notes) {
                    $isMe = Test-IsCurrentUser $n $cache
                    $createdTs = ConvertTo-DateOffset $n.created_at
                    $activityTs = Get-NoteActivityTime $n
                    if ($isMe) {
                        if ($null -ne $createdTs -and ($null -eq $latestOwnNoteTime -or $createdTs -gt $latestOwnNoteTime)) {
                            $latestOwnNoteTime = $createdTs
                        }
                    } elseif ((-not [bool]$n.resolvable) -and (-not $lastIsMe)) {
                        if ($null -eq $activityTs) { continue }
                        $nonResolvableOtherNotes.Add([pscustomobject]@{
                            id         = if ($null -ne $n.id) { [string]$n.id } else { "" }
                            activityTs = $activityTs
                            stamp      = Format-IsoTimestampPrecise $activityTs
                            author     = Get-ShortAuthor $n
                        })
                    }
                }
            }
        }

        if ($detailStatus -eq "requested_changes") {
            $reasons.Add("changes_requested")
        }

        $hasNonThreadNewComment = $false
        foreach ($nr in $nonResolvableOtherNotes) {
            if ($null -eq $latestOwnNoteTime -or $nr.activityTs -gt $latestOwnNoteTime) {
                $nrToken = if (-not [string]::IsNullOrWhiteSpace($nr.id) -or -not [string]::IsNullOrWhiteSpace($nr.stamp)) {
                    "n:$($nr.id):$($nr.stamp)"
                } else {
                    ""
                }
                if ($detailStatus -eq "mergeable") {
                    if (-not [string]::IsNullOrWhiteSpace($nrToken)) {
                        [void]$nextSuppressed.Add($nrToken)
                    }
                    continue
                }
                if (-not [string]::IsNullOrWhiteSpace($nrToken) -and $prevSuppressed.Contains($nrToken)) {
                    [void]$nextSuppressed.Add($nrToken)
                    continue
                }
                $hasNonThreadNewComment = $true
                if (-not [string]::IsNullOrWhiteSpace($nrToken)) {
                    $commentTokenItems.Add([pscustomobject]@{
                        token  = $nrToken
                        ts     = $nr.activityTs.ToUnixTimeMilliseconds()
                        author = $nr.author
                    })
                }
                if ($null -eq $commentAuthor -or ($null -eq $latestCommentTime -or $nr.activityTs -gt $latestCommentTime)) {
                    $latestCommentTime = $nr.activityTs
                    if (-not [string]::IsNullOrWhiteSpace($nr.author)) {
                        $commentAuthor = $nr.author
                    }
                }
            }
        }

        $commentTokens = $null
        $commentAuthors = $null
        if ($unresolvedFromOther -or $hasNonThreadNewComment) {
            $reasons.Add("comment")
            if ($commentTokenItems.Count -gt 0) {
                $capped = $commentTokenItems | Sort-Object -Property ts -Descending | Select-Object -First 100
                $tokenSet = New-Object 'System.Collections.Generic.HashSet[string]'
                $finalTokens = New-Object 'System.Collections.Generic.List[string]'
                $authorMap = [ordered]@{}
                foreach ($item in $capped) {
                    $tok = [string]$item.token
                    if ($tokenSet.Add($tok)) {
                        $finalTokens.Add($tok)
                        if (-not [string]::IsNullOrWhiteSpace([string]$item.author)) {
                            $authorMap[$tok] = [string]$item.author
                        }
                    }
                }
                $finalTokens.Sort()
                if ($finalTokens.Count -gt 0) {
                    $commentTokens = [string[]]$finalTokens.ToArray()
                }
                if ($authorMap.Count -gt 0) {
                    $commentAuthors = $authorMap
                }
            }
        }

        $pipelineToken = $null
        if ($pipelineStatus -eq "failed") {
            $reasons.Add("pipeline_failed")
            if ($details.head_pipeline) {
                $pipeId = if ($null -ne $details.head_pipeline.id) { [string]$details.head_pipeline.id } else { "" }
                $pipeStamp = Format-IsoTimestampPrecise $details.head_pipeline.updated_at
                if ([string]::IsNullOrWhiteSpace($pipeStamp)) {
                    $pipeStamp = Format-IsoTimestampPrecise $details.head_pipeline.finished_at
                }
                if ([string]::IsNullOrWhiteSpace($pipeStamp)) {
                    $pipeStamp = Format-IsoTimestampPrecise $details.head_pipeline.created_at
                }
                if (-not [string]::IsNullOrWhiteSpace($pipeId) -or -not [string]::IsNullOrWhiteSpace($pipeStamp)) {
                    $pipelineToken = "${pipeId}:${pipeStamp}"
                }
            }
        }

        if ($hasConflicts -or $detailStatus -eq "conflict" -or $detailStatus -eq "need_rebase") {
            $reasons.Add("conflict")
        }

        if ($reasons.Count -eq 0 -and (-not $isDraft) -and (-not $hasConflicts) -and $blockingResolved) {
            $pipelineGreen = ($pipelineStatus -eq "success")
            $canMerge = ($detailStatus -eq "mergeable") -or ([string]::IsNullOrWhiteSpace($detailStatus) -and $details.merge_status -eq "can_be_merged")
            if ($canMerge -and $pipelineGreen) {
                $approvals = Invoke-GitLabGet "/projects/$($mr.project_id)/merge_requests/$($mr.iid)/approvals"
                $approvedBy = ConvertTo-FlatArray $approvals.approved_by
                if ($approvals -and [bool]$approvals.approved -and $approvedBy.Length -gt 0) {
                    $reasons.Add("ready_to_merge")
                }
            }
        }

        if ($reasons.Count -gt 0) {
            $entryResult = [ordered]@{
                project_id      = [int]$mr.project_id
                iid             = [int]$mr.iid
                repo            = Get-RepoName $details
                web_url         = [string]$details.web_url
                reasons         = [string[]]$reasons.ToArray()
                detail          = $commentAuthor
                updated_at      = $updatedAt
                comment_tokens  = $commentTokens
                comment_authors = $commentAuthors
                pipeline_token  = $pipelineToken
            }
        }

        $suppressedArr = New-Object 'System.Collections.Generic.List[string]'
        foreach ($st in $nextSuppressed) { $suppressedArr.Add($st) }
        $suppressedArr.Sort()

        $entryObj = @{
            cache_key              = $cacheKey
            checked_at             = $nowMs
            pipeline_status        = $pipelineStatus
            suppressed_note_tokens = if ($suppressedArr.Count -gt 0) { [string[]]$suppressedArr.ToArray() } else { $null }
            result                 = $entryResult
        }
        $nextEntries[$key] = $entryObj
        $cache.entries[$key] = $entryObj
        # Checkpoint progress so slow cold runs on VPN do not restart from scratch if timed out.
        Save-CacheFile $cache $CacheFile
    }

    if ($null -ne $entryResult) {
        $results.Add($entryResult)
    }
}

foreach ($key in $cache.entries.Keys) {
    if ($nextEntries.ContainsKey($key) -or $key -notmatch '^([0-9]+)!([0-9]+)$') { continue }
    $previous = $cache.entries[$key]
    if ($previous.cache_key -eq "merged") {
        # Replay once in case the previous SSH response was lost.
        $results.Add($previous.result)
        continue
    }
    try {
        $final = Invoke-GitLabGet "/projects/$($Matches[1])/merge_requests/$($Matches[2])"
    } catch {
        if ($_.Exception.Response.StatusCode -in 403, 404) { continue }
        throw
    }
    if ($final.state -eq "merged") {
        $merged = [ordered]@{
            project_id = [int]$final.project_id
            iid        = [int]$final.iid
            repo       = Get-RepoName $final
            web_url    = [string]$final.web_url
            reasons    = @("merged")
            updated_at = Format-IsoTimestamp $final.merged_at
        }
        $results.Add($merged)
        $nextEntries[$key] = @{ cache_key = "merged"; result = $merged }
    } elseif ($final.state -in "opened", "locked") {
        # A merge can temporarily lock the MR. Keep its signals until the state settles.
        $nextEntries[$key] = $previous
        if ($null -ne $previous.result) { $results.Add($previous.result) }
    }
}
$cache.entries = $nextEntries
Save-CacheFile $cache $CacheFile

$payload = [ordered]@{
    version        = 1
    merge_requests = [object[]]$results.ToArray()
}
Write-Output ($payload | ConvertTo-Json -Depth 6 -Compress)
