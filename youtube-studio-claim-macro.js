// ==UserScript==
// @name         YouTube Studio 소유권 주장 자동 정리 매크로
// @namespace    local.youtube.studio.claim.macro
// @version      2.0.0
// @description  수익 창출 요건 미충족(소유권 주장) 영상에 대해 곡 삭제 시도 -> 불가 시 모든 사운드 음소거 -> 저장 -> 변경사항 확인 반복
// @match        https://studio.youtube.com/*
// @grant        none
// ==/UserScript==

(() => {
  'use strict';

  const STATE = {
    running: false,
    stopRequested: false,
    processedKeys: new Set(),
    delayMs: 700,
    stats: { processed: 0, skipped: 0, failed: 0 },
  };

  document.getElementById('yt-claim-macro-panel')?.remove();

  const panel = document.createElement('div');
  panel.id = 'yt-claim-macro-panel';
  Object.assign(panel.style, {
    position: 'fixed',
    top: '16px',
    right: '16px',
    zIndex: '999999',
    background: 'rgba(20, 20, 20, 0.94)',
    color: '#fff',
    border: '1px solid #444',
    borderRadius: '10px',
    padding: '10px 12px',
    fontFamily: 'sans-serif',
    fontSize: '12px',
    width: '260px',
    boxShadow: '0 4px 16px rgba(0,0,0,0.45)',
  });

  panel.innerHTML = `
    <div style="font-weight:700; margin-bottom:6px; display:flex; justify-content:space-between; align-items:center;">
      <span>소유권 주장 매크로 v2</span>
      <span id="yt-cm-count" style="color:#aaa;">완료:0 / 건너뜀:0</span>
    </div>
    <div id="yt-cm-status" style="color:#9ad1ff; margin-bottom:8px; line-height:1.35; min-height:34px;">대기 중 (채널 콘텐츠 목록에서 시작)</div>
    <div style="display:flex; gap:6px;">
      <button id="yt-cm-start" style="flex:1; padding:6px; border:none; border-radius:6px; background:#2e7d32; color:#fff; cursor:pointer; font-weight:600;">시작</button>
      <button id="yt-cm-stop" style="flex:1; padding:6px; border:none; border-radius:6px; background:#c62828; color:#fff; cursor:pointer; font-weight:600;">중지</button>
    </div>
  `;
  document.body.appendChild(panel);

  const statusEl = panel.querySelector('#yt-cm-status');
  const countEl = panel.querySelector('#yt-cm-count');

  const updateCount = () => {
    countEl.textContent = `완료:${STATE.stats.processed} / 건너뜀:${STATE.stats.skipped}`;
  };

  const log = (msg) => {
    statusEl.textContent = msg;
    console.log(`[YT-Claim-Macro] ${msg}`);
  };

  const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  const norm = (text) => (text || '').replace(/\s+/g, ' ').trim();

  const isVisible = (el) => {
    if (!el) return false;
    const style = getComputedStyle(el);
    if (style.display === 'none' || style.visibility === 'hidden' || style.opacity === '0') return false;
    const rect = el.getBoundingClientRect();
    return rect.width > 0 && rect.height > 0;
  };

  const isDisabled = (el) => {
    if (!el) return true;
    return (
      el.disabled ||
      el.hasAttribute('disabled') ||
      el.getAttribute('aria-disabled') === 'true' ||
      el.closest('[disabled],[aria-disabled="true"]') !== null
    );
  };

  function findButtons(pattern, root = document) {
    const re = pattern instanceof RegExp ? pattern : new RegExp(pattern);
    return Array.from(root.querySelectorAll('button, ytcp-button, [role="button"]')).filter((el) => {
      if (!isVisible(el)) return false;
      const t = norm(el.innerText || el.textContent || el.getAttribute('aria-label'));
      return re.test(t);
    });
  }

  function findRadios(pattern, root = document) {
    const re = pattern instanceof RegExp ? pattern : new RegExp(pattern);
    return Array.from(root.querySelectorAll('tp-yt-paper-radio-button, [role="radio"], ytcp-radio-button')).filter((el) => {
      if (!isVisible(el)) return false;
      const t = norm(el.innerText || el.textContent || el.getAttribute('aria-label'));
      return re.test(t);
    });
  }

  async function waitFor(fn, timeoutMs = 10000, intervalMs = 250) {
    const end = Date.now() + timeoutMs;
    while (Date.now() < end) {
      if (STATE.stopRequested) return null;
      const res = fn();
      if (res) return res;
      await sleep(intervalMs);
    }
    return null;
  }

  async function clickEl(el, label = '') {
    if (!el) return false;
    el.scrollIntoView({ block: 'center', inline: 'center' });
    await sleep(120);
    el.click();
    if (label) log(label);
    await sleep(STATE.delayMs);
    return true;
  }

  // 목록에서 '수익 창출 요건을 충족하지 않음' 영상 찾기
  function findNextVideoRow() {
    const rows = Array.from(document.querySelectorAll('ytcp-video-row')).filter(isVisible);
    for (const row of rows) {
      const text = norm(row.innerText);
      const link = row.querySelector('a[href*="/video/"]');
      const key = link ? link.getAttribute('href') : text.slice(0, 80);
      if (STATE.processedKeys.has(key)) continue;

      const claimBadge = Array.from(row.querySelectorAll('span, div, ytcp-video-list-cell-monetization, ytcp-video-list-cell-restrictions'))
        .find((el) => isVisible(el) && /수익 창출 요건을 충족하지 않음|수익 창출\s*\.\.\.|소유권 주장/.test(norm(el.textContent)));

      if (claimBadge) {
        return { row, claimBadge, key, title: norm(link?.textContent || text.slice(0, 40)) };
      }
    }
    return null;
  }

  // 소유권 주장 개요 모달 닫기
  async function closeClaimOverview() {
    const closeBtns = findButtons(/^닫기$/);
    if (closeBtns.length > 0) {
      await clickEl(closeBtns[closeBtns.length - 1], '소유권 주장 개요 닫기');
    } else {
      history.back();
      await sleep(1000);
    }
  }

  // 소유권 주장 개요 내부 처리
  async function handleClaimOverview() {
    await sleep(600);

    // 이미 편집 진행 중이면 건너뛰기
    if (/동영상 편집 진행 중/.test(norm(document.body.innerText))) {
      log('이미 동영상 편집 진행 중 → 건너뜀');
      await closeClaimOverview();
      return 'skipped';
    }

    // 활성화된 '조치 취하기' 버튼 찾기
    const actionBtn = await waitFor(
      () => findButtons(/^조치 취하기$/).find((b) => !isDisabled(b)),
      6000
    );
    if (!actionBtn) {
      log('활성화된 조치 취하기 버튼 없음 → 건너뜀');
      await closeClaimOverview();
      return 'skipped';
    }

    await clickEl(actionBtn, '조치 취하기 클릭');

    // 조치 선택 다이얼로그에서 '곡 삭제' 버튼 선택
    const removeSongBtn = await waitFor(
      () => findButtons(/곡 삭제/).find((b) => /소유권 주장이 제기된 노래를 삭제|음성과 같은 기타 사운드/.test(norm(b.innerText)) || norm(b.innerText) === '곡 삭제'),
      6000
    );
    if (!removeSongBtn) {
      log('곡 삭제 옵션 없음 → 건너뜀');
      const cancelBtn = findButtons(/^취소$/)[0];
      if (cancelBtn) await clickEl(cancelBtn, '취소');
      await closeClaimOverview();
      return 'skipped';
    }
    await clickEl(removeSongBtn, '곡 삭제 선택');

    // '계속' 버튼 클릭
    const continueBtn = await waitFor(
      () => findButtons(/^계속$/).find((b) => !isDisabled(b)),
      5000
    );
    if (continueBtn) {
      await clickEl(continueBtn, '계속 클릭');
    }

    await sleep(900);

    // 방법 선택: 가능하면 '곡 삭제', 불가능하면 '소유권 주장이 제기된 세그먼트에서 모든 사운드 음소거'
    const songRadio = findRadios(/곡 삭제/)[0];
    const muteAllRadio = findRadios(/소유권 주장이 제기된 세그먼트에서 모든 사운드 음소거|모든 사운드 음소거/)[0];

    if (songRadio && !isDisabled(songRadio)) {
      await clickEl(songRadio, '방법: 곡 삭제');
    } else if (muteAllRadio && !isDisabled(muteAllRadio)) {
      await clickEl(muteAllRadio, '방법: 모든 사운드 음소거');
    }

    // '저장' 클릭 (곡 삭제 저장 불가 시 모든 사운드 음소거로 재시도)
    let saveBtn = await waitFor(() => findButtons(/^저장$/).find((b) => !isDisabled(b)), 4000);
    if (!saveBtn && muteAllRadio && !isDisabled(muteAllRadio)) {
      await clickEl(muteAllRadio, '곡 삭제 불가 → 모든 사운드 음소거 재선택');
      saveBtn = await waitFor(() => findButtons(/^저장$/).find((b) => !isDisabled(b)), 4000);
    }

    if (!saveBtn) {
      log('저장 버튼 비활성화 → 건너뜀');
      const cancels = findButtons(/^취소$/);
      if (cancels.length) await clickEl(cancels[cancels.length - 1], '취소');
      await closeClaimOverview();
      return 'skipped';
    }
    await clickEl(saveBtn, '저장 클릭');

    // '변경사항이 영구적으로 적용된다는 사실을 이해하였습니다.' 체크박스 체크
    const checkbox = await waitFor(() => {
      const cbs = Array.from(document.querySelectorAll('tp-yt-paper-checkbox, ytcp-checkbox-lit, [role="checkbox"]')).filter(isVisible);
      return cbs.find((el) => /변경사항이 영구적으로 적용된다는 사실을 이해하였습니다/.test(norm(el.innerText || el.textContent || el.getAttribute('aria-label')))) || cbs[cbs.length - 1];
    }, 6000);

    if (!checkbox) {
      log('변경사항 확인 체크박스를 찾지 못함');
      await closeClaimOverview();
      return 'failed';
    }

    const isChecked = checkbox.checked || checkbox.getAttribute('aria-checked') === 'true';
    if (!isChecked) {
      await clickEl(checkbox, '변경사항 확인 체크');
    }

    // '변경사항 확인' 버튼 클릭
    const confirmBtn = await waitFor(
      () => findButtons(/^변경사항 확인$/).find((b) => !isDisabled(b)),
      5000
    );
    if (!confirmBtn) {
      log('변경사항 확인 버튼 비활성화');
      await closeClaimOverview();
      return 'failed';
    }
    await clickEl(confirmBtn, '변경사항 확인 클릭');

    await sleep(1500);
    await closeClaimOverview();
    return 'processed';
  }

  async function runLoop() {
    if (STATE.running) return;
    STATE.running = true;
    STATE.stopRequested = false;

    try {
      // 이미 소유권 주장 개요가 열려 있다면 현재 영상부터 처리
      if (/소유권 주장 개요/.test(norm(document.body.innerText))) {
        const res = await handleClaimOverview();
        if (res === 'processed') STATE.stats.processed++;
        else if (res === 'skipped') STATE.stats.skipped++;
        else STATE.stats.failed++;
        updateCount();
      }

      while (!STATE.stopRequested) {
        const next = await waitFor(() => findNextVideoRow(), 4000);
        if (!next) {
          // 다음 페이지 버튼 확인
          const nextPageBtn = document.querySelector('ytcp-icon-button#navigate-after');
          if (nextPageBtn && !isDisabled(nextPageBtn) && isVisible(nextPageBtn)) {
            await clickEl(nextPageBtn, '다음 페이지로 이동');
            await sleep(1500);
            continue;
          }
          log('처리할 영상을 모두 확인했습니다!');
          break;
        }

        STATE.processedKeys.add(next.key);
        log(`영상 열기: ${next.title}`);

        // 행의 '수익 창출 요건을 충족하지 않음' 배지에 hover & click
        next.claimBadge.scrollIntoView({ block: 'center' });
        await sleep(150);
        next.claimBadge.dispatchEvent(new MouseEvent('mouseenter', { bubbles: true }));
        next.claimBadge.dispatchEvent(new MouseEvent('mouseover', { bubbles: true }));
        next.claimBadge.click();

        const viewDetailsBtn = await waitFor(() => findButtons(/^세부정보 보기$/)[0], 5000);
        if (!viewDetailsBtn) {
          STATE.stats.skipped++;
          updateCount();
          log(`세부정보 보기 없음 → 건너뜀: ${next.title}`);
          continue;
        }

        await clickEl(viewDetailsBtn, '세부정보 보기 클릭');

        const res = await handleClaimOverview();
        if (res === 'processed') STATE.stats.processed++;
        else if (res === 'skipped') STATE.stats.skipped++;
        else STATE.stats.failed++;
        updateCount();

        await sleep(800);
      }
    } catch (err) {
      log(`오류: ${err?.message || err}`);
      console.error(err);
    } finally {
      STATE.running = false;
      if (STATE.stopRequested) log('사용자에 의해 중지됨');
    }
  }

  panel.querySelector('#yt-cm-start').addEventListener('click', runLoop);
  panel.querySelector('#yt-cm-stop').addEventListener('click', () => {
    STATE.stopRequested = true;
    log('중지 요청됨...');
  });
})();
