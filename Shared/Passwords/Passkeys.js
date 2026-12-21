// Brauser's passkeys. Runs in the page's world (that's where sites call WebAuthn), takes
// over `navigator.credentials.create/get` for passkeys, and hands them to Brauser, which
// is the authenticator. Brauser checks the page's real origin itself, so a page calling
// the message handler directly can't get anything it couldn't get from WebAuthn.
(() => {
  const credentials = navigator.credentials;
  const handler = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.brauserPasskeys;
  if (!credentials || !handler || window.__brauserPasskeys) return;
  Object.defineProperty(window, '__brauserPasskeys', { value: true });
  const post = handler.postMessage.bind(handler);
  const originalCreate = credentials.create.bind(credentials);
  const originalGet = credentials.get.bind(credentials);

  const bytes = (source) => {
    if (source instanceof ArrayBuffer) return new Uint8Array(source);
    if (ArrayBuffer.isView(source)) return new Uint8Array(source.buffer, source.byteOffset, source.byteLength);
    throw new TypeError('Expected an ArrayBuffer or a view of one.');
  };
  const encode = (source) => {
    let text = '';
    for (const b of bytes(source)) text += String.fromCharCode(b);
    return btoa(text).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  };
  const decode = (text) => {
    let base64 = text.replace(/-/g, '+').replace(/_/g, '/');
    while (base64.length % 4) base64 += '=';
    const binary = atob(base64);
    const out = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
    return out.buffer;
  };
  const failure = (name, message) => new DOMException(message || 'The operation either timed out or was not allowed.', name);

  let counter = 0;
  const ask = (payload, signal) => new Promise((resolve, reject) => {
    if (signal && signal.aborted) { reject(signal.reason ?? failure('AbortError', 'The operation was aborted.')); return; }
    const id = ++counter;
    const onAbort = () => {
      post({ type: 'abort', id }).catch(() => {});
      reject(signal.reason ?? failure('AbortError', 'The operation was aborted.'));
    };
    if (signal) signal.addEventListener('abort', onAbort, { once: true });
    post(Object.assign({ id }, payload)).then((answer) => {
      if (signal) signal.removeEventListener('abort', onAbort);
      if (!answer || answer.error) reject(failure(answer ? answer.error : 'NotAllowedError', answer && answer.message));
      else resolve(answer);
    }, () => reject(failure('NotAllowedError')));
  });

  const define = (object, key, value) => Object.defineProperty(object, key, { value, enumerable: true, configurable: true });

  // Real PublicKeyCredential objects can't be made from script, so these are objects with the
  // same prototype and their own values: `instanceof` and every property work.
  const credential = (answer, created) => {
    const responseProto = created ? window.AuthenticatorAttestationResponse : window.AuthenticatorAssertionResponse;
    const response = Object.create(responseProto ? responseProto.prototype : Object.prototype);
    define(response, 'clientDataJSON', decode(answer.clientDataJSON));
    if (created) {
      define(response, 'attestationObject', decode(answer.attestationObject));
      define(response, 'getTransports', () => ['internal']);
      define(response, 'getAuthenticatorData', () => decode(answer.authenticatorData));
      define(response, 'getPublicKey', () => decode(answer.publicKey));
      define(response, 'getPublicKeyAlgorithm', () => -7);
    } else {
      define(response, 'authenticatorData', decode(answer.authenticatorData));
      define(response, 'signature', decode(answer.signature));
      define(response, 'userHandle', answer.userHandle ? decode(answer.userHandle) : null);
    }
    const proto = window.PublicKeyCredential ? window.PublicKeyCredential.prototype : Object.prototype;
    const result = Object.create(proto);
    const extensions = answer.extensions || {};
    define(result, 'id', answer.id);
    define(result, 'rawId', decode(answer.id));
    define(result, 'type', 'public-key');
    define(result, 'authenticatorAttachment', 'platform');
    define(result, 'response', response);
    define(result, 'getClientExtensionResults', () => extensions);
    define(result, 'toJSON', () => ({
      id: answer.id, rawId: answer.id, type: 'public-key', authenticatorAttachment: 'platform',
      clientExtensionResults: extensions,
      response: created
        ? { clientDataJSON: answer.clientDataJSON, attestationObject: answer.attestationObject,
            authenticatorData: answer.authenticatorData, transports: ['internal'],
            publicKey: answer.publicKey, publicKeyAlgorithm: -7 }
        : { clientDataJSON: answer.clientDataJSON, authenticatorData: answer.authenticatorData,
            signature: answer.signature, userHandle: answer.userHandle || null },
    }));
    return result;
  };

  const create = function (options) {
    const pk = options && options.publicKey;
    if (!pk || (pk.authenticatorSelection && pk.authenticatorSelection.authenticatorAttachment === 'cross-platform')) {
      return originalCreate(options);
    }
    let payload;
    try {
      payload = {
        type: 'create',
        rpId: pk.rp && pk.rp.id, rpName: pk.rp && pk.rp.name,
        userId: encode(pk.user.id), userName: pk.user.name, displayName: pk.user.displayName,
        challenge: encode(pk.challenge),
        algs: (pk.pubKeyCredParams || []).map((p) => p.alg),
        exclude: (pk.excludeCredentials || []).map((c) => encode(c.id)),
        credProps: !!(pk.extensions && pk.extensions.credProps),
      };
    } catch (error) {
      return Promise.reject(error);
    }
    return ask(payload, options.signal).then((answer) => credential(answer, true));
  };

  const get = function (options) {
    const pk = options && options.publicKey;
    if (!pk) return originalGet(options);
    let payload;
    try {
      payload = {
        type: 'get', rpId: pk.rpId, challenge: encode(pk.challenge),
        allow: (pk.allowCredentials || []).map((c) => encode(c.id)),
        conditional: options.mediation === 'conditional',
      };
    } catch (error) {
      return Promise.reject(error);
    }
    return ask(payload, options.signal).then((answer) => credential(answer, false));
  };

  Object.defineProperty(credentials, 'create', { value: create, configurable: true, writable: true });
  Object.defineProperty(credentials, 'get', { value: get, configurable: true, writable: true });

  const PKC = window.PublicKeyCredential;
  if (PKC) {
    const yes = () => Promise.resolve(true);
    Object.defineProperty(PKC, 'isUserVerifyingPlatformAuthenticatorAvailable', { value: yes, configurable: true, writable: true });
    Object.defineProperty(PKC, 'isConditionalMediationAvailable', { value: yes, configurable: true, writable: true });
    Object.defineProperty(PKC, 'getClientCapabilities', {
      value: () => Promise.resolve({
        conditionalCreate: false, conditionalGet: true, hybridTransport: false,
        passkeyPlatformAuthenticator: true, userVerifyingPlatformAuthenticator: true,
        relatedOrigins: false, signalAllAcceptedCredentials: false,
        signalCurrentUserDetails: false, signalUnknownCredential: false,
      }),
      configurable: true, writable: true,
    });
  }
})();
