import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

const source = readFileSync(new URL('../app.js', import.meta.url), 'utf8');

function fixture() {
  const calls = [];
  const context = {
    tokens: { idToken: 'admin-session' },
    state: { feedbackLimit: 50, feedbackBusy: false },
    elements: {
      feedbackLimitSelect: { value: '50' },
      feedbackShowLessButton: {}, feedbackShowMoreButton: {}, feedbackPageMeta: {},
    },
    t: (_, values) => `Showing ${values.shown}`,
    formatWholeNumber: String,
    loadFeedback: options => calls.push({ limit: context.state.feedbackLimit, ...options }),
  };
  const constants = source.slice(source.indexOf('const DEFAULT_FEEDBACK_LIMIT'), source.indexOf('const DEFAULT_OVERVIEW_USERS_LIMIT'));
  const handlers = source.slice(source.indexOf('function handleFeedbackLimitChange()'), source.indexOf('function handleAdminUsersTableClick('));
  const render = source.slice(source.indexOf('function renderFeedbackPagination('), source.indexOf('function renderTrackedUsersPagination('));
  runInNewContext(constants + handlers + render, context);
  return { context, calls };
}

test('selecting 200 requests 200 feedback rows while preserving selection', () => {
  const { context, calls } = fixture();
  context.elements.feedbackLimitSelect.value = '200';
  context.handleFeedbackLimitChange();
  assert.equal(calls[0].limit, 200);
  assert.equal(calls[0].autoSelect, false);
});

test('show more advances through bulk limits past the old 40 row cap', () => {
  const { context, calls } = fixture();
  for (let i = 0; i < 5; i++) context.handleFeedbackShowMore();
  assert.deepEqual(calls.map(call => call.limit), [100, 200, 500, 1000]);
  context.renderFeedbackPagination(1000, true);
  assert.equal(context.elements.feedbackLimitSelect.value, '1000');
  assert.equal(context.elements.feedbackShowMoreButton.disabled, true);
  context.handleFeedbackShowLess();
  assert.equal(calls.at(-1).limit, 50);
});

test('show more stays available at 13 rows when the API reports more results', () => {
  const { context } = fixture();
  context.renderFeedbackPagination(13, true);
  assert.equal(context.elements.feedbackShowMoreButton.disabled, false);
  assert.equal(context.elements.feedbackPageMeta.textContent, 'Showing 13');
  context.renderFeedbackPagination(13, false);
  assert.equal(context.elements.feedbackShowMoreButton.disabled, true);
});

test('busy and signed out sessions cannot change the list limit', () => {
  const { context, calls } = fixture();
  context.state.feedbackBusy = true;
  context.elements.feedbackLimitSelect.value = '200';
  context.handleFeedbackLimitChange();
  context.renderFeedbackPagination(50, true);
  assert.equal(context.elements.feedbackLimitSelect.disabled, true);
  assert.equal(context.elements.feedbackLimitSelect.value, '50');
  context.state.feedbackBusy = false;
  context.tokens = null;
  context.elements.feedbackLimitSelect.value = '500';
  context.handleFeedbackLimitChange();
  assert.equal(calls.length, 0);
});
