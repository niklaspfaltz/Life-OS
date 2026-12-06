import { createHash, timingSafeEqual, verify, X509Certificate, type KeyObject } from 'node:crypto';
import { decodeCbor } from './cbor.js';
import { appAttestNonce, certificateExtension } from './der.js';

/**
 * Verification of Apple App Attest objects, following "Validating apps that connect to your
 * server" (Apple Developer documentation). Pure functions: storage of keys, challenges and
 * counters lives in `AppAttestService`.
 */

export class AppAttestError extends Error {}

export type AttestEnvironment = 'production' | 'development';

const NONCE_EXTENSION_OID = '1.2.840.113635.100.8.2';
const AAGUID_PRODUCTION = Buffer.concat([Buffer.from('appattest', 'ascii'), Buffer.alloc(7)]);
const AAGUID_DEVELOPMENT = Buffer.from('appattestdevelop', 'ascii');

export interface AttestationCheck {
  /** CBOR attestation object from `DCAppAttestService.attestKey`. */
  attestationObject: Buffer;
  /** The one-time challenge the server issued; the app attests SHA-256 of it. */
  challenge: Buffer;
  /** Key identifier from `generateKey` (base64 of SHA-256 of the public key). */
  keyId: string;
}

export interface AttestationPolicy {
  /** `<Team ID>.<bundle identifier>` */
  appId: string;
  allowDevelopment: boolean;
  root: X509Certificate;
  now: number;
}

export interface AttestedKey {
  publicKeyPem: string;
  environment: AttestEnvironment;
  /** Apple's receipt, for the optional fraud-metric check with Apple's server. */
  receipt: Buffer;
}

const sha256 = (...parts: Buffer[]) => {
  const hash = createHash('sha256');
  for (const part of parts) hash.update(part);
  return hash.digest();
};

const same = (a: Buffer, b: Buffer) => a.length === b.length && timingSafeEqual(a, b);

function field(map: unknown, key: string): unknown {
  if (!(map instanceof Map)) throw new AppAttestError('Object is not a CBOR map');
  return map.get(key);
}

function bytes(value: unknown, name: string): Buffer {
  if (!Buffer.isBuffer(value)) throw new AppAttestError(`${name} is missing`);
  return value;
}

function checkValidity(cert: X509Certificate, now: number, name: string): void {
  const from = new Date(cert.validFrom).getTime();
  const to = new Date(cert.validTo).getTime();
  if (!(from <= now && now <= to)) throw new AppAttestError(`${name} certificate is not valid now`);
}

/** Uncompressed EC point (0x04 ‖ X ‖ Y) of a P-256 public key. */
function uncompressedPoint(key: KeyObject): Buffer {
  const jwk = key.export({ format: 'jwk' });
  if (jwk.kty !== 'EC' || jwk.crv !== 'P-256' || !jwk.x || !jwk.y) throw new AppAttestError('Credential key is not P-256');
  return Buffer.concat([Buffer.from([4]), Buffer.from(jwk.x, 'base64url'), Buffer.from(jwk.y, 'base64url')]);
}

export function verifyAttestation(input: AttestationCheck, policy: AttestationPolicy): AttestedKey {
  const keyId = Buffer.from(input.keyId, 'base64');
  if (keyId.length !== 32) throw new AppAttestError('Key identifier must be 32 bytes');

  let object: unknown;
  try {
    object = decodeCbor(input.attestationObject);
  } catch (error) {
    throw new AppAttestError(`Attestation is not valid CBOR: ${(error as Error).message}`);
  }
  if (field(object, 'fmt') !== 'apple-appattest') throw new AppAttestError('Unexpected attestation format');
  const statement = field(object, 'attStmt');
  const authData = bytes(field(object, 'authData'), 'authData');
  const chain = field(statement, 'x5c');
  if (!Array.isArray(chain) || chain.length < 2) throw new AppAttestError('Certificate chain is missing');
  const receipt = bytes(field(statement, 'receipt'), 'receipt');

  // 1. The credential certificate chains to Apple's App Attestation root.
  let credential: X509Certificate;
  let intermediate: X509Certificate;
  try {
    credential = new X509Certificate(bytes(chain[0], 'credential certificate'));
    intermediate = new X509Certificate(bytes(chain[1], 'intermediate certificate'));
  } catch (error) {
    if (error instanceof AppAttestError) throw error;
    throw new AppAttestError('Certificate could not be parsed');
  }
  const root = policy.root;
  if (!intermediate.checkIssued(root) || !intermediate.verify(root.publicKey)) {
    throw new AppAttestError('Intermediate certificate is not issued by the App Attest root');
  }
  if (!intermediate.ca) throw new AppAttestError('Intermediate certificate is not a CA');
  if (!credential.checkIssued(intermediate) || !credential.verify(intermediate.publicKey)) {
    throw new AppAttestError('Credential certificate is not issued by the intermediate');
  }
  checkValidity(root, policy.now, 'Root');
  checkValidity(intermediate, policy.now, 'Intermediate');
  checkValidity(credential, policy.now, 'Credential');

  // 2–4. The certificate's nonce extension equals SHA-256(authData ‖ SHA-256(challenge)).
  const nonce = sha256(authData, sha256(input.challenge));
  const extension = certificateExtension(Buffer.from(credential.raw), NONCE_EXTENSION_OID);
  if (!extension) throw new AppAttestError('Credential certificate has no nonce');
  if (!same(appAttestNonce(extension), nonce)) throw new AppAttestError('Nonce does not match the challenge');

  // 5. The key identifier is SHA-256 of the credential's public key.
  const point = uncompressedPoint(credential.publicKey);
  if (!same(sha256(point), keyId)) throw new AppAttestError('Key identifier does not match the certificate');

  // 6–9. Authenticator data: app identity, counter zero, environment, credential id.
  if (authData.length < 55) throw new AppAttestError('Authenticator data is too short');
  if (!same(authData.subarray(0, 32), sha256(Buffer.from(policy.appId, 'utf8')))) {
    throw new AppAttestError('Attestation is for a different app');
  }
  if (authData.readUInt32BE(33) !== 0) throw new AppAttestError('Attestation counter is not zero');
  const aaguid = authData.subarray(37, 53);
  let environment: AttestEnvironment;
  if (same(aaguid, AAGUID_PRODUCTION)) environment = 'production';
  else if (same(aaguid, AAGUID_DEVELOPMENT)) environment = 'development';
  else throw new AppAttestError('Unknown App Attest environment');
  if (environment === 'development' && !policy.allowDevelopment) {
    throw new AppAttestError('Development attestations are not accepted');
  }
  const idLength = authData.readUInt16BE(53);
  const credentialId = authData.subarray(55, 55 + idLength);
  if (credentialId.length !== idLength || !same(credentialId, keyId)) {
    throw new AppAttestError('Credential id does not match the key identifier');
  }

  return {
    publicKeyPem: credential.publicKey.export({ format: 'pem', type: 'spki' }).toString(),
    environment,
    receipt,
  };
}

export interface AssertionCheck {
  /** CBOR assertion from `DCAppAttestService.generateAssertion`. */
  assertion: Buffer;
  /** The bytes the app hashed into the assertion's client data hash. */
  clientData: Buffer;
  publicKeyPem: string;
  appId: string;
  previousCounter: number;
}

/** Returns the assertion's counter, which the caller stores; it must only ever increase. */
export function verifyAssertion(input: AssertionCheck): number {
  let object: unknown;
  try {
    object = decodeCbor(input.assertion);
  } catch (error) {
    throw new AppAttestError(`Assertion is not valid CBOR: ${(error as Error).message}`);
  }
  const signature = bytes(field(object, 'signature'), 'signature');
  const authData = bytes(field(object, 'authenticatorData'), 'authenticatorData');
  if (authData.length < 37) throw new AppAttestError('Authenticator data is too short');

  const nonce = sha256(authData, sha256(input.clientData));
  let valid = false;
  try {
    valid = verify('sha256', nonce, input.publicKeyPem, signature);
  } catch {
    valid = false;
  }
  if (!valid) throw new AppAttestError('Assertion signature is not valid');
  if (!same(authData.subarray(0, 32), sha256(Buffer.from(input.appId, 'utf8')))) {
    throw new AppAttestError('Assertion is for a different app');
  }
  const counter = authData.readUInt32BE(33);
  if (counter <= input.previousCounter) throw new AppAttestError('Assertion counter did not increase');
  return counter;
}
