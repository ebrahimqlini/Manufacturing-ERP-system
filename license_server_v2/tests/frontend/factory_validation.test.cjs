const test = require('node:test');
const assert = require('node:assert/strict');

const { validateFactoryInput } = require(
  '../../app/static/admin/factory_validation.js',
);

const valid = {
  username: 'demo_factory',
  factory_name: 'مصنع تجريبي',
  owner_name: 'أحمد محمد',
  email: 'demo.factory@example.com',
  owner_phone: '01012345678',
};

test('accepts the documented Arabic sample', () => {
  assert.deepEqual(validateFactoryInput(valid), {});
});

test('accepts English names', () => {
  assert.deepEqual(
    validateFactoryInput({
      ...valid,
      factory_name: 'Acme Factory',
      owner_name: 'Ahmed Mohamed',
    }),
    {},
  );
});

test('accepts all Egyptian mobile prefixes', () => {
  for (const prefix of ['010', '011', '012', '015']) {
    assert.deepEqual(
      validateFactoryInput({ ...valid, owner_phone: prefix + '12345678' }),
      {},
      prefix,
    );
  }
});

test('rejects invalid usernames', () => {
  for (const username of [
    '',
    'ab',
    'bad name',
    'bad-name',
    'bad.name',
    'مصنع',
    'bad!',
    'a'.repeat(33),
  ]) {
    assert.ok(validateFactoryInput({ ...valid, username }).username, username);
  }
});

test('rejects factory names with digits or symbols', () => {
  for (const factory_name of ['Factory 1', 'Factory@Home', '', '123']) {
    assert.ok(
      validateFactoryInput({ ...valid, factory_name }).factory_name,
      factory_name,
    );
  }
});

test('rejects owner names with digits or symbols', () => {
  for (const owner_name of ['Ahmed 1', 'Ahmed@Ali', 'Ahmed_Ali', '', '123']) {
    assert.ok(
      validateFactoryInput({ ...valid, owner_name }).owner_name,
      owner_name,
    );
  }
});

test('accepts an apostrophe in the owner name', () => {
  assert.deepEqual(
    validateFactoryInput({ ...valid, owner_name: "Ahmed O'Neil" }),
    {},
  );
});

test('rejects incomplete or invalid email addresses', () => {
  for (const email of [
    'user@',
    'user.com',
    '@gmail.com',
    '',
    'two words@example.com',
  ]) {
    assert.ok(validateFactoryInput({ ...valid, email }).email, email);
  }
});

test('rejects invalid phone numbers', () => {
  for (const owner_phone of [
    '0101234567',
    '010123456789',
    '01312345678',
    '0121234567a',
    '010 123 4567',
    '',
  ]) {
    assert.ok(
      validateFactoryInput({ ...valid, owner_phone }).owner_phone,
      owner_phone,
    );
  }
});
