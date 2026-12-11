import { base64ToBytes, sha256Hex, toArrayBuffer } from "../auth/crypto";
import { AppError } from "../types";

/**
 * Official Apple Root CA - G3 trust anchor metadata (https://www.apple.com/certificateauthority/).
 * Used by `LiveStoreKitJWSVerifier` to pin the root certificate in StoreKit 2 `x5c` chains.
 */
export const APPLE_ROOT_CA_G3_SUBJECT =
  "CN=Apple Root CA - G3, OU=Apple Certification Authority, O=Apple Inc., C=US";

/**
 * SHA-256 fingerprint (lowercase hex) of the official Apple Root CA - G3 DER certificate.
 */
export const APPLE_ROOT_CA_G3_SHA256_FINGERPRINT =
  "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179";

// Standard ASN.1 OIDs for Apple StoreKit 2 ECDSA x5c certificate chains
const OID_EC_PUBLIC_KEY = "1.2.840.10045.2.1";
const OID_CURVE_P256 = "1.2.840.10045.3.1.7";
const OID_CURVE_P384 = "1.3.132.0.34";
const OID_ECDSA_WITH_SHA256 = "1.2.840.10045.4.3.2";
const OID_ECDSA_WITH_SHA384 = "1.2.840.10045.4.3.3";

export type SupportedEcCurve = "P-256" | "P-384";

export interface ParsedX509Certificate {
  tbsRaw: Uint8Array;
  validityNotBeforeMs: number;
  validityNotAfterMs: number;
  spkiDer: Uint8Array;
  spkiCurve: SupportedEcCurve;
  signatureAlgorithmOid: string;
  signatureValueDer: Uint8Array;
}

export async function computeDerCertificateSha256(
  derBytes: Uint8Array,
): Promise<string> {
  return sha256Hex(derBytes);
}

export async function isTrustedAppleRootG3(
  rootCertDer: Uint8Array,
  extraTrustedFingerprints: readonly string[] = [],
): Promise<boolean> {
  const fingerprint = (await computeDerCertificateSha256(rootCertDer)).toLowerCase();
  if (fingerprint === APPLE_ROOT_CA_G3_SHA256_FINGERPRINT) {
    return true;
  }
  return extraTrustedFingerprints.some(
    (allowed) => allowed.toLowerCase() === fingerprint,
  );
}

interface DerTlv {
  tag: number;
  headerLength: number;
  contentStart: number;
  contentLength: number;
  totalEnd: number;
}

function readDerTlv(bytes: Uint8Array, offset: number): DerTlv {
  if (offset >= bytes.length) {
    throw new Error("Unexpected end of DER input.");
  }
  const tag = bytes[offset];
  const lengthByte = bytes[offset + 1];
  if (tag === undefined || lengthByte === undefined) {
    throw new Error("Truncated DER header.");
  }

  let contentLength = 0;
  let headerLength = 2;

  if ((lengthByte & 0x80) === 0) {
    contentLength = lengthByte;
  } else {
    const numOctets = lengthByte & 0x7f;
    if (numOctets === 0 || numOctets > 4 || offset + 2 + numOctets > bytes.length) {
      throw new Error("Unsupported or truncated DER length encoding.");
    }
    for (let i = 0; i < numOctets; i += 1) {
      const octet = bytes[offset + 2 + i];
      if (octet === undefined) {
        throw new Error("Truncated DER length octets.");
      }
      contentLength = (contentLength << 8) | octet;
    }
    headerLength = 2 + numOctets;
  }

  const contentStart = offset + headerLength;
  const totalEnd = contentStart + contentLength;
  if (totalEnd > bytes.length) {
    throw new Error("DER element extends beyond buffer.");
  }

  return { tag, headerLength, contentStart, contentLength, totalEnd };
}

function decodeDerOid(bytes: Uint8Array, start: number, end: number): string {
  if (start >= end) {
    throw new Error("Empty DER OID.");
  }
  const firstByte = bytes[start];
  if (firstByte === undefined) {
    throw new Error("Missing first OID byte.");
  }

  const arcs: number[] = [Math.floor(firstByte / 40), firstByte % 40];
  let value = 0;
  let inMultibyte = false;

  for (let i = start + 1; i < end; i += 1) {
    const b = bytes[i];
    if (b === undefined) {
      throw new Error("Truncated OID.");
    }
    value = (value << 7) | (b & 0x7f);
    if ((b & 0x80) === 0) {
      arcs.push(value);
      value = 0;
      inMultibyte = false;
    } else {
      inMultibyte = true;
    }
  }

  if (inMultibyte) {
    throw new Error("Unterminated multibyte OID arc.");
  }

  return arcs.join(".");
}

function parseAsn1TimeToMs(bytes: Uint8Array, tlv: DerTlv): number {
  const ascii = new TextDecoder("ascii").decode(
    bytes.slice(tlv.contentStart, tlv.totalEnd),
  );

  if (tlv.tag === 0x17) {
    // UTCTime: YYMMDDHHMMSSZ (RFC 5280: YY >= 50 -> 19YY, else 20YY)
    const match = /^(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/.exec(ascii);
    if (!match) {
      throw new Error(`Invalid ASN.1 UTCTime: ${ascii}`);
    }
    const yy = Number.parseInt(match[1] ?? "0", 10);
    const year = yy >= 50 ? 1900 + yy : 2000 + yy;
    return Date.UTC(
      year,
      Number.parseInt(match[2] ?? "1", 10) - 1,
      Number.parseInt(match[3] ?? "1", 10),
      Number.parseInt(match[4] ?? "0", 10),
      Number.parseInt(match[5] ?? "0", 10),
      Number.parseInt(match[6] ?? "0", 10),
    );
  }

  if (tlv.tag === 0x18) {
    // GeneralizedTime: YYYYMMDDHHMMSSZ
    const match = /^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})Z$/.exec(ascii);
    if (!match) {
      throw new Error(`Invalid ASN.1 GeneralizedTime: ${ascii}`);
    }
    return Date.UTC(
      Number.parseInt(match[1] ?? "1970", 10),
      Number.parseInt(match[2] ?? "1", 10) - 1,
      Number.parseInt(match[3] ?? "1", 10),
      Number.parseInt(match[4] ?? "0", 10),
      Number.parseInt(match[5] ?? "0", 10),
      Number.parseInt(match[6] ?? "0", 10),
    );
  }

  throw new Error(`Unsupported ASN.1 time tag: 0x${tlv.tag.toString(16)}`);
}

function parseAlgorithmIdentifierOids(bytes: Uint8Array, algSeq: DerTlv): string[] {
  if (algSeq.tag !== 0x30) {
    throw new Error("AlgorithmIdentifier must be a SEQUENCE.");
  }
  const oids: string[] = [];
  let cursor = algSeq.contentStart;
  while (cursor < algSeq.totalEnd) {
    const elem = readDerTlv(bytes, cursor);
    if (elem.tag === 0x06) {
      oids.push(decodeDerOid(bytes, elem.contentStart, elem.totalEnd));
    }
    cursor = elem.totalEnd;
  }
  return oids;
}

/**
 * Parses an X.509 certificate DER buffer extracting `tbsCertificate` raw bytes,
 * validity timestamps, SubjectPublicKeyInfo + curve, signature algorithm OID,
 * and signature BIT STRING bytes.
 */
export function parseX509CertificateDer(certDer: Uint8Array): ParsedX509Certificate {
  // Certificate ::= SEQUENCE { tbsCertificate, signatureAlgorithm, signatureValue }
  const certSeq = readDerTlv(certDer, 0);
  if (certSeq.tag !== 0x30 || certSeq.totalEnd !== certDer.length) {
    throw new Error("X.509 certificate must be a single DER SEQUENCE.");
  }

  const tbsSeq = readDerTlv(certDer, certSeq.contentStart);
  if (tbsSeq.tag !== 0x30) {
    throw new Error("X.509 tbsCertificate must be a SEQUENCE.");
  }
  const tbsRaw = certDer.slice(certSeq.contentStart, tbsSeq.totalEnd);

  const outerSigAlgSeq = readDerTlv(certDer, tbsSeq.totalEnd);
  const outerSigOids = parseAlgorithmIdentifierOids(certDer, outerSigAlgSeq);
  const signatureAlgorithmOid = outerSigOids[0];
  if (!signatureAlgorithmOid) {
    throw new Error("X.509 certificate missing outer signatureAlgorithm OID.");
  }

  const sigValueBitString = readDerTlv(certDer, outerSigAlgSeq.totalEnd);
  if (sigValueBitString.tag !== 0x03 || sigValueBitString.contentLength < 2) {
    throw new Error("X.509 signatureValue must be a non-empty BIT STRING.");
  }
  if (certDer[sigValueBitString.contentStart] !== 0x00) {
    throw new Error("X.509 signatureValue BIT STRING must have 0 unused bits.");
  }
  const signatureValueDer = certDer.slice(
    sigValueBitString.contentStart + 1,
    sigValueBitString.totalEnd,
  );

  // Walk tbsCertificate fields
  let cursor = tbsSeq.contentStart;
  const tbsEnd = tbsSeq.totalEnd;

  // Optional [0] EXPLICIT version (tag 0xA0)
  const firstField = readDerTlv(certDer, cursor);
  if (firstField.tag === 0xa0) {
    cursor = firstField.totalEnd;
  }

  // serialNumber, signature, issuer (3 fields)
  for (let i = 0; i < 3; i += 1) {
    if (cursor >= tbsEnd) {
      throw new Error("X.509 tbsCertificate truncated before validity.");
    }
    cursor = readDerTlv(certDer, cursor).totalEnd;
  }

  // validity ::= SEQUENCE { notBefore Time, notAfter Time }
  const validitySeq = readDerTlv(certDer, cursor);
  if (validitySeq.tag !== 0x30) {
    throw new Error("X.509 validity must be a SEQUENCE.");
  }
  const notBeforeTlv = readDerTlv(certDer, validitySeq.contentStart);
  const notAfterTlv = readDerTlv(certDer, notBeforeTlv.totalEnd);
  const validityNotBeforeMs = parseAsn1TimeToMs(certDer, notBeforeTlv);
  const validityNotAfterMs = parseAsn1TimeToMs(certDer, notAfterTlv);
  cursor = validitySeq.totalEnd;

  // subject
  if (cursor >= tbsEnd) {
    throw new Error("X.509 tbsCertificate missing subject.");
  }
  cursor = readDerTlv(certDer, cursor).totalEnd;

  // subjectPublicKeyInfo ::= SEQUENCE { algorithm AlgorithmIdentifier, subjectPublicKey BIT STRING }
  if (cursor >= tbsEnd) {
    throw new Error("X.509 tbsCertificate missing SubjectPublicKeyInfo.");
  }
  const spkiTlv = readDerTlv(certDer, cursor);
  if (spkiTlv.tag !== 0x30) {
    throw new Error("X.509 SubjectPublicKeyInfo must be a SEQUENCE.");
  }
  const spkiDer = certDer.slice(cursor, spkiTlv.totalEnd);

  const spkiAlgSeq = readDerTlv(certDer, spkiTlv.contentStart);
  const spkiOids = parseAlgorithmIdentifierOids(certDer, spkiAlgSeq);
  if (spkiOids[0] !== OID_EC_PUBLIC_KEY) {
    throw new Error(`Unsupported X.509 SPKI algorithm OID: ${spkiOids[0] ?? "none"}`);
  }

  let spkiCurve: SupportedEcCurve;
  if (spkiOids[1] === OID_CURVE_P256) {
    spkiCurve = "P-256";
  } else if (spkiOids[1] === OID_CURVE_P384) {
    spkiCurve = "P-384";
  } else {
    throw new Error(`Unsupported X.509 EC curve OID: ${spkiOids[1] ?? "none"}`);
  }

  return {
    tbsRaw,
    validityNotBeforeMs,
    validityNotAfterMs,
    spkiDer,
    spkiCurve,
    signatureAlgorithmOid,
    signatureValueDer,
  };
}

/**
 * Extracts raw SubjectPublicKeyInfo (SPKI) DER bytes from an X.509 certificate DER buffer.
 */
export function extractSpkiFromX509Der(certDer: Uint8Array): Uint8Array {
  return parseX509CertificateDer(certDer).spkiDer;
}

function derIntegerToFixedBytes(
  derBytes: Uint8Array,
  intTlv: DerTlv,
  targetLength: number,
): Uint8Array {
  if (intTlv.tag !== 0x02 || intTlv.contentLength === 0) {
    throw new Error("ECDSA DER signature component must be a non-empty INTEGER.");
  }
  let start = intTlv.contentStart;
  const end = intTlv.totalEnd;
  const firstByte = derBytes[start];
  if (firstByte === undefined || (firstByte & 0x80) !== 0) {
    throw new Error("ECDSA signature integer must be non-negative.");
  }

  // Strip leading zero padding byte(s) used for positive sign encoding
  while (start < end - 1 && derBytes[start] === 0x00) {
    start += 1;
  }

  const rawLen = end - start;
  if (rawLen > targetLength) {
    throw new Error(
      `ECDSA integer length ${rawLen} exceeds curve coordinate size ${targetLength}.`,
    );
  }

  const out = new Uint8Array(targetLength);
  out.set(derBytes.slice(start, end), targetLength - rawLen);
  return out;
}

/**
 * Converts an ASN.1 DER-encoded ECDSA signature (`SEQUENCE { INTEGER r, INTEGER s }`)
 * into IEEE P1363 raw `r || s` format required by Web Crypto `crypto.subtle.verify`.
 */
export function derEcdsaSignatureToP1363(
  derSig: Uint8Array,
  coordSizeBytes: 32 | 48,
): Uint8Array {
  const seq = readDerTlv(derSig, 0);
  if (seq.tag !== 0x30 || seq.totalEnd !== derSig.length) {
    throw new Error("ECDSA DER signature must be a single SEQUENCE.");
  }
  const rTlv = readDerTlv(derSig, seq.contentStart);
  const sTlv = readDerTlv(derSig, rTlv.totalEnd);
  if (sTlv.totalEnd !== seq.totalEnd) {
    throw new Error("Unexpected trailing bytes in ECDSA DER signature.");
  }

  const rBytes = derIntegerToFixedBytes(derSig, rTlv, coordSizeBytes);
  const sBytes = derIntegerToFixedBytes(derSig, sTlv, coordSizeBytes);

  const p1363 = new Uint8Array(coordSizeBytes * 2);
  p1363.set(rBytes, 0);
  p1363.set(sBytes, coordSizeBytes);
  return p1363;
}

/**
 * Cryptographically verifies the entire StoreKit 2 `x5c` X.509 certificate chain:
 *   1. Every certificate is valid at `nowMs` (`notBefore <= nowMs <= notAfter`).
 *   2. The root certificate (`x5c[last]`) matches Apple Root CA - G3 SHA-256 fingerprint.
 *   3. Every adjacent certificate `x5c[i]` is cryptographically signed by `x5c[i + 1]`
 *      using ECDSA (`P-256`/SHA-256 or `P-384`/SHA-384) via Web Crypto.
 * Returns the verified leaf `CryptoKey` for JWS signature verification.
 */
export async function verifyAppleX5cCertificateChain(
  x5cBase64: readonly string[],
  nowMs: number,
  extraTrustedRootFingerprints: readonly string[] = [],
): Promise<{ leafPublicKey: CryptoKey; leafCurve: SupportedEcCurve }> {
  if (x5cBase64.length < 2 || x5cBase64.length > 6) {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: "We could not verify that purchase receipt. Please try again.",
      internalMessage: `Invalid x5c certificate chain length: ${x5cBase64.length}.`,
    });
  }

  const rawCerts: Uint8Array[] = [];
  const parsedCerts: ParsedX509Certificate[] = [];

  try {
    for (const b64 of x5cBase64) {
      const der = base64ToBytes(b64);
      rawCerts.push(der);
      parsedCerts.push(parseX509CertificateDer(der));
    }
  } catch (err: unknown) {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: "We could not verify that purchase receipt. Please try again.",
      internalMessage:
        err instanceof Error ? err.message : "Malformed X.509 certificate in x5c chain.",
    });
  }

  const rootDer = rawCerts[rawCerts.length - 1];
  if (!rootDer) {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: "We could not verify that purchase receipt. Please try again.",
      internalMessage: "Missing root certificate in x5c chain.",
    });
  }

  // 1. Pin root certificate against Apple Root CA - G3
  const trustedRoot = await isTrustedAppleRootG3(
    rootDer,
    extraTrustedRootFingerprints,
  );
  if (!trustedRoot) {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: "We could not verify that purchase receipt. Please try again.",
      internalMessage: "StoreKit JWS x5c root does not match Apple Root CA - G3.",
    });
  }

  // 2. Verify validity dates on EVERY certificate in the chain
  for (let i = 0; i < parsedCerts.length; i += 1) {
    const cert = parsedCerts[i];
    if (
      !cert ||
      nowMs < cert.validityNotBeforeMs ||
      nowMs > cert.validityNotAfterMs
    ) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try again.",
        internalMessage: `x5c certificate at index ${i} is expired or not yet valid.`,
      });
    }
  }

  // 3. Cryptographically verify every link cert[i] was signed by cert[i + 1]
  for (let i = 0; i < parsedCerts.length - 1; i += 1) {
    const child = parsedCerts[i];
    const issuer = parsedCerts[i + 1];
    if (!child || !issuer) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try again.",
        internalMessage: "Incomplete certificate chain pair.",
      });
    }

    let hashName: "SHA-256" | "SHA-384";
    if (child.signatureAlgorithmOid === OID_ECDSA_WITH_SHA256) {
      hashName = "SHA-256";
    } else if (child.signatureAlgorithmOid === OID_ECDSA_WITH_SHA384) {
      hashName = "SHA-384";
    } else {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try again.",
        internalMessage: `Unsupported x5c signature algorithm OID: ${child.signatureAlgorithmOid}`,
      });
    }

    const coordSize: 32 | 48 = issuer.spkiCurve === "P-384" ? 48 : 32;

    try {
      const issuerKey = await crypto.subtle.importKey(
        "spki",
        toArrayBuffer(issuer.spkiDer),
        { name: "ECDSA", namedCurve: issuer.spkiCurve },
        false,
        ["verify"],
      );
      const p1363Sig = derEcdsaSignatureToP1363(child.signatureValueDer, coordSize);
      const sigValid = await crypto.subtle.verify(
        { name: "ECDSA", hash: hashName },
        issuerKey,
        toArrayBuffer(p1363Sig),
        toArrayBuffer(child.tbsRaw),
      );
      if (!sigValid) {
        throw new Error(`x5c certificate signature invalid at index ${i}.`);
      }
    } catch (err: unknown) {
      throw new AppError({
        status: 400,
        code: "VALIDATION_ERROR",
        userMessage: "We could not verify that purchase receipt. Please try again.",
        internalMessage:
          err instanceof Error ? err.message : "x5c certificate chain signature check failed.",
      });
    }
  }

  const leaf = parsedCerts[0];
  if (!leaf) {
    throw new AppError({
      status: 400,
      code: "VALIDATION_ERROR",
      userMessage: "We could not verify that purchase receipt. Please try again.",
      internalMessage: "Missing leaf certificate in x5c chain.",
    });
  }

  const leafPublicKey = await crypto.subtle.importKey(
    "spki",
    toArrayBuffer(leaf.spkiDer),
    { name: "ECDSA", namedCurve: leaf.spkiCurve },
    true,
    ["verify"],
  );

  return { leafPublicKey, leafCurve: leaf.spkiCurve };
}
