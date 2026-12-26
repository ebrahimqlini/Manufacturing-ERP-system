/*
 * Factory registration validation shared by the admin UI.
 *
 * Kept dependency-free so it can run in the browser and under Node's test
 * runner. The backend applies the same rules independently; this is only the
 * user-facing layer.
 */
(function (global) {
  'use strict';

  const USERNAME = /^[A-Za-z0-9_]{3,32}$/;
  const FACTORY_NAME = /^[\p{L} -]+$/u;
  const OWNER_NAME = /^[\p{L} '-]+$/u;
  const EMAIL = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;
  const PHONE = /^01[0125][0-9]{8}$/;

  function validateFactoryInput(values) {
    const errors = {};
    const value = (key) => String(values[key] ?? '').trim();

    const username = value('username');
    if (!username) {
      errors.username = 'Factory username is required.';
    } else if (!USERNAME.test(username)) {
      errors.username =
        'Use 3-32 English letters, digits or underscores only (no spaces or symbols).';
    }

    const factoryName = value('factory_name');
    if (!factoryName) {
      errors.factory_name = 'Factory name is required.';
    } else if (!FACTORY_NAME.test(factoryName)) {
      errors.factory_name =
        'Use Arabic or English letters, spaces or hyphen only (no digits or symbols).';
    }

    const ownerName = value('owner_name');
    if (!ownerName) {
      errors.owner_name = 'Owner name is required.';
    } else if (!OWNER_NAME.test(ownerName)) {
      errors.owner_name =
        'Use Arabic or English letters, spaces, hyphen or apostrophe only (no digits or symbols).';
    }

    const email = value('email');
    if (!email) {
      errors.email = 'Email is required.';
    } else if (email.length > 254 || !EMAIL.test(email)) {
      errors.email = 'Enter a complete email such as name@example.com.';
    }

    const phone = value('owner_phone');
    if (!phone) {
      errors.owner_phone = 'Phone is required.';
    } else if (!/^[0-9]+$/.test(phone)) {
      errors.owner_phone = 'Phone must contain digits only (no letters, spaces or symbols).';
    } else if (phone.length !== 11) {
      errors.owner_phone = 'Phone must be exactly 11 digits.';
    } else if (!PHONE.test(phone)) {
      errors.owner_phone = 'Phone must start with 010, 011, 012 or 015.';
    }

    return errors;
  }

  const FactoryValidation = { validateFactoryInput };
  global.FactoryValidation = FactoryValidation;
  if (typeof module !== 'undefined' && module.exports) {
    module.exports = FactoryValidation;
  }
})(typeof window !== 'undefined' ? window : globalThis);
