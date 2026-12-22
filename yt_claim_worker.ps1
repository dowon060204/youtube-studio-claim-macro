param(
    [string]$StopFile = "",
    [int]$DelayMs = 650,
    [int]$MaxVideos = 0,
    [string]$SkipIds = ""
)

$OutputEncoding = [System.Text.Encoding]::UTF8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public class FocusGuard {
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
}
"@

$AE = [System.Windows.Automation.AutomationElement]
$CT = [System.Windows.Automation.ControlType]
$TS = [System.Windows.Automation.TreeScope]
$IP = [System.Windows.Automation.InvokePattern]
$TP = [System.Windows.Automation.TogglePattern]
$SP = [System.Windows.Automation.SelectionItemPattern]
$VP = [System.Windows.Automation.ValuePattern]
$SC = [System.Windows.Automation.ScrollItemPattern]
$TS_ON = [System.Windows.Automation.ToggleState]::On

function Emit([string]$msg) {
    [Console]::Out.WriteLine($msg)
    [Console]::Out.Flush()
}

function Should-Stop {
    return ($StopFile -ne "" -and (Test-Path -LiteralPath $StopFile))
}

function Sleep-Check([int]$ms) {
    $elapsed = 0
    while ($elapsed -lt $ms) {
        if (Should-Stop) { return $true }
        $step = [Math]::Min(150, $ms - $elapsed)
        Start-Sleep -Milliseconds $step
        $elapsed += $step
    }
    return $false
}

function Get-StudioDoc {
    $winCond = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::Window)
    $wins = $AE::RootElement.FindAll($TS::Children, $winCond)
    foreach ($w in $wins) {
        if ($w.Current.Name -like "*YouTube Studio*") {
            $docCond = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::Document)
            $docs = $w.FindAll($TS::Descendants, $docCond)
            foreach ($d in $docs) {
                $vpInst = $null
                if ($d.TryGetCurrentPattern($VP::Pattern, [ref]$vpInst)) {
                    if ($vpInst.Current.Value -like "*studio.youtube.com*") {
                        return $d
                    }
                }
                if ($d.Current.Name -like "*YouTube Studio*") {
                    return $d
                }
            }
        }
    }
    return $null
}

function Get-DocUrl($doc) {
    if (-not $doc) { return "" }
    $vpInst = $null
    if ($doc.TryGetCurrentPattern($VP::Pattern, [ref]$vpInst)) {
        return $vpInst.Current.Value
    }
    return ""
}

function Safe-Invoke($el) {
    if (-not $el) { return $false }
    $prevFg = [FocusGuard]::GetForegroundWindow()
    try {
        $p = $null
        if ($el.TryGetCurrentPattern($IP::Pattern, [ref]$p)) {
            $p.Invoke()
            $nowFg = [FocusGuard]::GetForegroundWindow()
            if ($prevFg -ne [IntPtr]::Zero -and $nowFg -ne $prevFg) {
                [void][FocusGuard]::SetForegroundWindow($prevFg)
            }
            return $true
        }
    } catch {}
    return $false
}

function Safe-Select($el) {
    if (-not $el) { return $false }
    $prevFg = [FocusGuard]::GetForegroundWindow()
    try {
        $p = $null
        if ($el.TryGetCurrentPattern($SP::Pattern, [ref]$p)) {
            $p.Select()
            $nowFg = [FocusGuard]::GetForegroundWindow()
            if ($prevFg -ne [IntPtr]::Zero -and $nowFg -ne $prevFg) {
                [void][FocusGuard]::SetForegroundWindow($prevFg)
            }
            return $true
        }
    } catch {}
    return (Safe-Invoke $el)
}

function Safe-ToggleOn($el) {
    if (-not $el) { return $false }
    $prevFg = [FocusGuard]::GetForegroundWindow()
    try {
        $tpInst = $null
        if ($el.TryGetCurrentPattern($TP::Pattern, [ref]$tpInst)) {
            if ($tpInst.Current.ToggleState -ne $TS_ON) {
                $tpInst.Toggle()
                $nowFg = [FocusGuard]::GetForegroundWindow()
                if ($prevFg -ne [IntPtr]::Zero -and $nowFg -ne $prevFg) {
                    [void][FocusGuard]::SetForegroundWindow($prevFg)
                }
            }
            return $true
        }
    } catch {}
    return $false
}

function Safe-ScrollIntoView($el) {
    # Chrome에서 ScrollIntoView가 창 포커스를 끌어오므로 의도적으로 비활성화
}

function Find-Buttons($doc, [string]$namePattern, [switch]$EnabledOnly) {
    $cond = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::Button)
    $all = $doc.FindAll($TS::Descendants, $cond)
    $res = New-Object System.Collections.ArrayList
    foreach ($b in $all) {
        if ($EnabledOnly -and -not $b.Current.IsEnabled) { continue }
        if ($b.Current.Name -match $namePattern) {
            [void]$res.Add($b)
        }
    }
    return $res
}

function Find-Radios($doc, [string]$namePattern) {
    $cond = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::RadioButton)
    $all = $doc.FindAll($TS::Descendants, $cond)
    $res = New-Object System.Collections.ArrayList
    foreach ($r in $all) {
        if ($r.Current.Name -match $namePattern) {
            [void]$res.Add($r)
        }
    }
    return $res
}

function Find-TextExists($doc, [string]$pattern) {
    $cond = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::Text)
    $all = $doc.FindAll($TS::Descendants, $cond)
    foreach ($t in $all) {
        if ($t.Current.Name -match $pattern) {
            return $true
        }
    }
    return $false
}

function Wait-For([scriptblock]$fn, [int]$timeoutMs = 8000, [int]$intervalMs = 300) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $timeoutMs) {
        if (Should-Stop) { return $null }
        $v = & $fn
        if ($null -ne $v) { return $v }
        Start-Sleep -Milliseconds $intervalMs
    }
    return $null
}

function Go-BackToContentList {
    $doc = Get-StudioDoc
    if (-not $doc) { return $false }

    # 1) 모달 닫기 버튼이 있으면 먼저 시도 (문서 내부 한정)
    $closes = Find-Buttons $doc "^닫기$" -EnabledOnly
    if ($closes.Count -gt 0 -and (Get-DocUrl $doc) -match "/videos/") {
        [void](Safe-Invoke $closes[$closes.Count - 1])
        [void](Sleep-Check 600)
        return $true
    }

    # 2) '채널 콘텐츠' 하이퍼링크 클릭 (edit/claims 페이지 왼쪽 상단)
    $linkCond = New-Object System.Windows.Automation.AndCondition(
        (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::Hyperlink)),
        (New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, "채널 콘텐츠"))
    )
    $backLink = $doc.FindFirst($TS::Descendants, $linkCond)
    if ($backLink) {
        [void](Safe-Invoke $backLink)
        $arrived = Wait-For {
            $dd = Get-StudioDoc
            if (-not $dd) { return $null }
            $u = Get-DocUrl $dd
            if ($u -match "/videos/") { return $true }
            return $null
        } 8000
        if ($arrived) {
            [void](Sleep-Check 900)
            return $true
        }
    }

    # 3) 일반 '콘텐츠' 메뉴 항목 시도
    $menuCond = New-Object System.Windows.Automation.AndCondition(
        (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::MenuItem)),
        (New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, "콘텐츠"))
    )
    $mi = $doc.FindFirst($TS::Descendants, $menuCond)
    if ($mi) {
        [void](Safe-Invoke $mi)
        [void](Sleep-Check 1200)
        return $true
    }
    return $false
}

function Ensure-FilterAndTab {
    $doc = Get-StudioDoc
    if (-not $doc) { return }
    $url = Get-DocUrl $doc

    # '라이브' 탭이 아닌 일반 동영상 탭으로 돌아온 경우 라이브 탭 클릭
    if ($url -notmatch "/videos/live") {
        $tabCond = New-Object System.Windows.Automation.AndCondition(
            (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::TabItem)),
            (New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, "라이브"))
        )
        $tab = $doc.FindFirst($TS::Descendants, $tabCond)
        if ($tab) {
            [void](Safe-Select $tab)
            Emit "LOG: 라이브 탭으로 전환"
            [void](Sleep-Check 1200)
        }
    }

    $doc = Get-StudioDoc
    $url = Get-DocUrl $doc
    # 필터가 풀렸으면 로그로 안내 (이미 URL에 NOT_MONETIZED 필터가 있으면 유지)
    if ($url -notmatch "NOT_MONETIZED") {
        Emit "LOG: 주의 - 현재 URL에 '수익 미창출' 필터가 보이지 않습니다: $url"
    }
}

function Handle-ClaimsPage([string]$videoLabel) {
    if (Sleep-Check 800) { return "stopped" }
    $doc = Get-StudioDoc
    if (-not $doc) { return "failed" }

    if (Find-TextExists $doc "동영상 편집 진행 중") {
        Emit "LOG: [$videoLabel] 이미 동영상 편집 진행 중 → 건너뜀"
        return "skipped"
    }

    $actionBtn = Wait-For {
        $d = Get-StudioDoc
        if (-not $d) { return $null }
        $bs = Find-Buttons $d "^조치 취하기$" -EnabledOnly
        if ($bs.Count -gt 0) { return $bs[0] }
        return $null
    } 6000

    if (-not $actionBtn) {
        Emit "LOG: [$videoLabel] 활성화된 '조치 취하기' 버튼 없음 → 건너뜀"
        return "skipped"
    }

    Safe-ScrollIntoView $actionBtn
    if (-not (Safe-Invoke $actionBtn)) {
        Emit "LOG: [$videoLabel] '조치 취하기' 클릭 실패"
        return "failed"
    }
    Emit "LOG: [$videoLabel] 조치 취하기 클릭"
    if (Sleep-Check $DelayMs) { return "stopped" }

    # 조치 다이얼로그에서 '곡 삭제' 버튼 선택
    $removeBtn = Wait-For {
        $d = Get-StudioDoc
        if (-not $d) { return $null }
        $bs = Find-Buttons $d "곡 삭제" -EnabledOnly
        if ($bs.Count -gt 0) { return $bs[0] }
        return $null
    } 6000

    if (-not $removeBtn) {
        Emit "LOG: [$videoLabel] '곡 삭제' 옵션 없음 → 취소 후 건너뜀"
        $cancels = Find-Buttons (Get-StudioDoc) "^취소$" -EnabledOnly
        if ($cancels.Count -gt 0) { [void](Safe-Invoke $cancels[$cancels.Count - 1]) }
        return "skipped"
    }

    [void](Safe-Invoke $removeBtn)
    Emit "LOG: [$videoLabel] 곡 삭제 선택"
    if (Sleep-Check $DelayMs) { return "stopped" }

    # '계속' 버튼 클릭
    $contBtn = Wait-For {
        $d = Get-StudioDoc
        if (-not $d) { return $null }
        $bs = Find-Buttons $d "^계속$" -EnabledOnly
        if ($bs.Count -gt 0) { return $bs[0] }
        return $null
    } 5000

    if ($contBtn) {
        [void](Safe-Invoke $contBtn)
        Emit "LOG: [$videoLabel] 계속 클릭"
        if (Sleep-Check 1000) { return "stopped" }
    }

    # 라디오 선택: 가능하면 '곡 삭제', 불가하면 '소유권 주장이 제기된 세그먼트에서 모든 사운드 음소거'
    $radioReady = Wait-For {
        $dd = Get-StudioDoc
        if (-not $dd) { return $null }
        $sr = Find-Radios $dd "^곡 삭제"
        $mr = Find-Radios $dd "모든 사운드 음소거"
        if ($sr.Count -gt 0 -or $mr.Count -gt 0) { return $true }
        return $null
    } 5000
    $d = Get-StudioDoc
    $songRadios = Find-Radios $d "^곡 삭제"
    $muteRadios = Find-Radios $d "모든 사운드 음소거"
    $modeLabel = ""
    $pickedSong = $false

    if ($songRadios.Count -gt 0 -and $songRadios[0].Current.IsEnabled) {
        [void](Safe-Select $songRadios[0])
        $pickedSong = $true
        $modeLabel = "곡 삭제"
        Emit "LOG: [$videoLabel] 방법 → 곡 삭제"
    } elseif ($muteRadios.Count -gt 0 -and $muteRadios[0].Current.IsEnabled) {
        [void](Safe-Select $muteRadios[0])
        $modeLabel = "모든 사운드 음소거"
        Emit "LOG: [$videoLabel] 곡 삭제 불가 → 모든 사운드 음소거"
    }
    if (Sleep-Check 500) { return "stopped" }

    # '저장' 클릭 (비활성화 시 '모든 사운드 음소거'로 폴백)
    $saveBtn = Wait-For {
        $dd = Get-StudioDoc
        if (-not $dd) { return $null }
        $bs = Find-Buttons $dd "^저장$" -EnabledOnly
        if ($bs.Count -gt 0) { return $bs[0] }
        return $null
    } 4000

    if (-not $saveBtn -and $pickedSong -and $muteRadios.Count -gt 0 -and $muteRadios[0].Current.IsEnabled) {
        Emit "LOG: [$videoLabel] 곡 삭제 저장 불가 → 모든 사운드 음소거 재시도"
        [void](Safe-Select $muteRadios[0])
        $modeLabel = "모든 사운드 음소거"
        if (Sleep-Check 500) { return "stopped" }
        $saveBtn = Wait-For {
            $dd = Get-StudioDoc
            if (-not $dd) { return $null }
            $bs = Find-Buttons $dd "^저장$" -EnabledOnly
            if ($bs.Count -gt 0) { return $bs[0] }
            return $null
        } 4000
    }

    if (-not $saveBtn) {
        Emit "LOG: [$videoLabel] 저장 버튼 비활성화 → 취소 후 건너뜀"
        $cancels = Find-Buttons (Get-StudioDoc) "^취소$" -EnabledOnly
        if ($cancels.Count -gt 0) { [void](Safe-Invoke $cancels[$cancels.Count - 1]) }
        return "skipped"
    }

    [void](Safe-Invoke $saveBtn)
    Emit "LOG: [$videoLabel] 저장 클릭 ($modeLabel)"
    if (Sleep-Check $DelayMs) { return "stopped" }

    # '변경사항이 영구적으로 적용된다는 사실을 이해하였습니다.' 체크박스 체크
    $cb = Wait-For {
        $dd = Get-StudioDoc
        if (-not $dd) { return $null }
        $cbCond = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::CheckBox)
        $cbs = $dd.FindAll($TS::Descendants, $cbCond)
        foreach ($c in $cbs) {
            if ($c.Current.Name -match "변경사항이 영구적으로 적용") { return $c }
        }
        return $null
    } 6000

    if (-not $cb) {
        Emit "LOG: [$videoLabel] 변경사항 확인 체크박스 못 찾음"
        $cancels = Find-Buttons (Get-StudioDoc) "^취소$" -EnabledOnly
        if ($cancels.Count -gt 0) { [void](Safe-Invoke $cancels[$cancels.Count - 1]) }
        return "failed"
    }

    if (Safe-ToggleOn $cb) {
        Emit "LOG: [$videoLabel] 변경사항 확인 체크 완료"
        if (Sleep-Check 300) { return "stopped" }
    }

    # '변경사항 확인' 버튼 클릭
    $confirmBtn = Wait-For {
        $dd = Get-StudioDoc
        if (-not $dd) { return $null }
        $bs = Find-Buttons $dd "^변경사항 확인$" -EnabledOnly
        if ($bs.Count -gt 0) { return $bs[0] }
        return $null
    } 5000

    if (-not $confirmBtn) {
        Emit "LOG: [$videoLabel] '변경사항 확인' 버튼 비활성화"
        return "failed"
    }

    [void](Safe-Invoke $confirmBtn)
    Emit "LOG: [$videoLabel] 변경사항 확인 완료! ($modeLabel)"
    if (Sleep-Check 1600) { return "stopped" }
    return "processed"
}

function Open-NextVideoFromList($doc, $processedIds) {
    # '수익 창출 요건을 충족하지 않음' DataItem 행들의 Y좌표 수집
    $claimCond = New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, "수익 창출 요건을 충족하지 않음")
    $claimCells = $doc.FindAll($TS::Descendants, $claimCond)
    $claimYs = New-Object System.Collections.ArrayList
    foreach ($cell in $claimCells) {
        $r = $cell.Current.BoundingRectangle
        [void]$claimYs.Add($r.Top + $r.Height / 2)
    }

    # 목록에서 /video/<ID>/edit 링크 탐색
    $linkCond = New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::Hyperlink)
    $links = $doc.FindAll($TS::Descendants, $linkCond)

    foreach ($lnk in $links) {
        $name = $lnk.Current.Name
        if (-not $name -or $name -match "^동영상 미리보기 이미지|^동영상에 .*개의 댓글") { continue }
        $vpInst = $null
        if (-not $lnk.TryGetCurrentPattern($VP::Pattern, [ref]$vpInst)) { continue }
        $href = $vpInst.Current.Value
        if ($href -notmatch "/video/([^/]+)/edit") { continue }
        $vid = $Matches[1]
        if ($processedIds.Contains($vid)) { continue }

        # '수익 창출 요건을 충족하지 않음' 셀이 있다면 같은 행인지 확인
        if ($claimYs.Count -gt 0) {
            $lr = $lnk.Current.BoundingRectangle
            $ly = $lr.Top + $lr.Height / 2
            $matched = $false
            foreach ($cy in $claimYs) {
                if ([Math]::Abs($ly - $cy) -lt 55) {
                    $matched = $true
                    break
                }
            }
            if (-not $matched) { continue }
        }

        return @{ Link = $lnk; Id = $vid; Title = $name }
    }
    return $null
}

# === 메인 루프 ===
Emit "LOG: YouTube Studio 문서 탐색 중 (마우스·키보드 미사용 백그라운드 UIA 모드)..."
$doc = Get-StudioDoc
if (-not $doc) {
    Emit "ERROR: 열려 있는 YouTube Studio 브라우저 탭을 찾을 수 없습니다."
    exit 1
}
Emit "LOG: YouTube Studio 연결 완료! URL=$(Get-DocUrl $doc)"

$processedIds = New-Object 'System.Collections.Generic.HashSet[string]'
if ($SkipIds) {
    foreach ($sid in ($SkipIds -split ",")) {
        $trimmed = $sid.Trim()
        if ($trimmed) { [void]$processedIds.Add($trimmed) }
    }
}
$doneCount = 0
$skipCount = 0
$failCount = 0
$pageIndex = 1

# 이미 /video/<ID>/claims 페이지에 있다면 현재 영상부터 처리
$initUrl = Get-DocUrl $doc
if ($initUrl -match "/video/([^/]+)/claims") {
    $vid = $Matches[1]
    [void]$processedIds.Add($vid)
    Emit "LOG: 현재 열린 소유권 주장 페이지부터 처리 → $vid"
    $res = Handle-ClaimsPage $vid
    if ($res -eq "processed") { $doneCount++ }
    elseif ($res -eq "skipped") { $skipCount++ }
    elseif ($res -eq "failed") { $failCount++ }
    Emit "STATS: $doneCount,$skipCount,$failCount"
    [void](Go-BackToContentList)
    Ensure-FilterAndTab
}

while (-not (Should-Stop)) {
    if ($MaxVideos -gt 0 -and ($doneCount + $skipCount + $failCount) -ge $MaxVideos) {
        Emit "DONE: 설정한 최대 개수($MaxVideos) 도달 (완료:$doneCount, 건너뜀:$skipCount, 실패:$failCount)"
        break
    }

    $doc = Get-StudioDoc
    if (-not $doc) {
        Emit "ERROR: YouTube Studio 탭 연결이 끊어졌습니다."
        break
    }

    $url = Get-DocUrl $doc
    if ($url -match "/video/([^/]+)/edit") {
        $vid = $Matches[1]
        [void]$processedIds.Add($vid)
        $miCond = New-Object System.Windows.Automation.AndCondition(
            (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::MenuItem)),
            (New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, "소유권 주장"))
        )
        $mi = $doc.FindFirst($TS::Descendants, $miCond)
        if ($mi) {
            [void](Safe-Invoke $mi)
            [void](Wait-For {
                $dd = Get-StudioDoc
                if ($dd -and (Get-DocUrl $dd) -match "/claims") { return $true }
                return $null
            } 7000)
            $res = Handle-ClaimsPage $vid
            if ($res -eq "processed") { $doneCount++ }
            elseif ($res -eq "skipped") { $skipCount++ }
            elseif ($res -eq "failed") { $failCount++ }
            Emit "STATS: $doneCount,$skipCount,$failCount"
        }
        [void](Go-BackToContentList)
        Ensure-FilterAndTab
        continue
    }

    # 목록이 완전히 로딩될 때까지 최대 6초 대기
    $next = Wait-For {
        $dd = Get-StudioDoc
        if (-not $dd) { return $null }
        return (Open-NextVideoFromList $dd $processedIds)
    } 6000 400
    if (-not $next) {
        $doc = Get-StudioDoc
        $nextBtns = Find-Buttons $doc "다음 페이지로 이동" -EnabledOnly
        if ($nextBtns.Count -gt 0) {
            $pageIndex++
            Emit "LOG: 다음 페이지($pageIndex)로 이동합니다."
            [void](Safe-Invoke $nextBtns[0])
            if (Sleep-Check 2200) { break }
            continue
        }
        Emit "DONE: 처리할 영상을 모두 확인했습니다! (완료:$doneCount, 건너뜀:$skipCount, 실패:$failCount)"
        break
    }

    [void]$processedIds.Add($next.Id)
    Emit "LOG: 영상 열기 → $($next.Title) ($($next.Id))"
    Safe-ScrollIntoView $next.Link
    [void](Sleep-Check 150)

    if (-not (Safe-Invoke $next.Link)) {
        Emit "LOG: [$($next.Title)] 링크 열기 실패"
        $failCount++
        Emit "STATS: $doneCount,$skipCount,$failCount"
        continue
    }

    $editReady = Wait-For {
        $dd = Get-StudioDoc
        if ($dd -and (Get-DocUrl $dd) -match "/video/$($next.Id)/edit") { return $true }
        return $null
    } 8000

    if (-not $editReady) {
        Emit "LOG: [$($next.Title)] 편집 페이지 이동 타임아웃"
        $failCount++
        Emit "STATS: $doneCount,$skipCount,$failCount"
        continue
    }
    if (Sleep-Check 600) { break }

    # 왼쪽 '소유권 주장' 메뉴 클릭
    $mi = Wait-For {
        $dd = Get-StudioDoc
        if (-not $dd) { return $null }
        $miCond = New-Object System.Windows.Automation.AndCondition(
            (New-Object System.Windows.Automation.PropertyCondition($AE::ControlTypeProperty, $CT::MenuItem)),
            (New-Object System.Windows.Automation.PropertyCondition($AE::NameProperty, "소유권 주장"))
        )
        return $dd.FindFirst($TS::Descendants, $miCond)
    } 6000

    if (-not $mi) {
        Emit "LOG: [$($next.Title)] '소유권 주장' 메뉴 없음 → 건너뜀"
        $skipCount++
        Emit "STATS: $doneCount,$skipCount,$failCount"
        [void](Go-BackToContentList)
        Ensure-FilterAndTab
        continue
    }

    [void](Safe-Invoke $mi)
    $claimsReady = Wait-For {
        $dd = Get-StudioDoc
        if ($dd -and (Get-DocUrl $dd) -match "/video/$($next.Id)/claims") { return $true }
        return $null
    } 8000

    if (-not $claimsReady) {
        Emit "LOG: [$($next.Title)] 소유권 주장 페이지 이동 타임아웃"
        $failCount++
        Emit "STATS: $doneCount,$skipCount,$failCount"
        [void](Go-BackToContentList)
        Ensure-FilterAndTab
        continue
    }

    $res = Handle-ClaimsPage $next.Title
    if ($res -eq "processed") { $doneCount++ }
    elseif ($res -eq "skipped") { $skipCount++ }
    elseif ($res -eq "failed") { $failCount++ }
    Emit "STATS: $doneCount,$skipCount,$failCount"

    if (Should-Stop) { break }
    [void](Go-BackToContentList)
    Ensure-FilterAndTab
    if (Sleep-Check 600) { break }
}

if (Should-Stop) {
    Emit "LOG: 사용자 요청으로 중지되었습니다."
}
