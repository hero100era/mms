import { isProductionEnv } from '../env.ts'
import { createCipheriv, createDecipheriv, randomBytes, createHash } from 'node:crypto'
import type { Pool } from 'pg'

import type { Alerter } from './alerter.ts'
import { getRetentionClass } from './retention.ts'
import type { RetentionClassCode } from './retention.ts'

export interface CryptoShredPayload {
  enc: true
  alg: 'AES-256-GCM'
  subjectId: string
  iv: string // base64
  tag: string // base64
  ciphertext: string // base64
  aadVersion?: 1
  retentionClass?: RetentionClassCode
}

export class CryptoShreddedError extends Error {
  readonly subjectId: string

  constructor(subjectId: string) {
    super(`Cryptographic key for data subject ${subjectId} has been permanently shredded. Personal data is unrecoverable.`)
    this.name = 'CryptoShreddedError'
    this.subjectId = subjectId
  }
}

export interface KeyRecord {
  subjectId: string
  keyStatus: 'active' | 'shredded'
  algorithm: string
  keyBuffer: Buffer | null // null when shredded
  fingerprint: string
}

export interface CryptoShredderOptions {
  masterKey?: Buffer // 32-byte master key used to wrap DEKs
  pool?: Pool
  alerter?: Alerter
}

export class CryptoShredder {
  private readonly masterKey: Buffer
  private readonly pool?: Pool
  private readonly alerter?: Alerter
  private readonly memoryKeyStore = new Map<string, KeyRecord>()
  private readonly trackedKeyBuffers = new Map<string, Set<WeakRef<Buffer>>>()

  constructor(options: CryptoShredderOptions = {}) {
    this.alerter = options.alerter
    if (options.masterKey) {
      if (options.masterKey.length !== 32) {
        throw new Error('Master key must be exactly 32 bytes (256 bits)')
      }
      this.masterKey = options.masterKey
    } else {
      // Sourced from environment or default dev/test key
      let envKey = process.env.MMS_CRYPTO_SHRED_MASTER_KEY || process.env.CRYPTO_SHRED_MASTER_KEY
      if (envKey) {
        let trimmedKey = envKey.trim()
        if (!/^[0-9a-f]{64}$/i.test(trimmedKey)) {
          throw new Error('Master key from environment must be exactly 32 bytes (64 hex characters)')
        }
        this.masterKey = Buffer.from(trimmedKey, 'hex')
      } else if (isProductionEnv()) {
        // This key wraps every DEK: a published default would let anyone holding
        // a database dump decrypt the data a shred was supposed to destroy.
        throw new Error('MMS_CRYPTO_SHRED_MASTER_KEY is required in production')
      } else {
        this.masterKey = Buffer.from('0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef', 'hex')
      }
    }
    this.pool = options.pool
  }

  private keyWrapAad(subjectId: string): Buffer {
    return Buffer.from(`mms:dek:v1:${subjectId}`, 'utf8')
  }

  private fieldAad(subjectId: string, retentionClass?: RetentionClassCode): Buffer {
    return Buffer.from(
      retentionClass ? `mms:field:v1:${subjectId}:${retentionClass}` : `mms:field:v1:${subjectId}`,
      'utf8',
    )
  }

  private assertRetentionClassEligible(retentionClass?: RetentionClassCode): void {
    if (!retentionClass) return
    let policy = getRetentionClass(retentionClass)
    if (!policy.cryptoShredEligible) {
      throw new Error(
        `Retention class ${retentionClass} (${policy.name}) is not eligible for cryptographic shredding`,
      )
    }
  }

  /**
   * Encrypts a Data Encryption Key (DEK) with the master key using AES-256-GCM
   */
  private wrapKey(dek: Buffer, subjectId: string): string {
    let iv = randomBytes(12)
    let cipher = createCipheriv('aes-256-gcm', this.masterKey, iv)
    cipher.setAAD(this.keyWrapAad(subjectId))
    let wrapped = Buffer.concat([cipher.update(dek), cipher.final()])
    let tag = cipher.getAuthTag()
    return JSON.stringify({
      v: 1,
      iv: iv.toString('base64'),
      tag: tag.toString('base64'),
      data: wrapped.toString('base64'),
    })
  }

  /**
   * Decrypts a wrapped Data Encryption Key (DEK) using the master key
   */
  private unwrapKey(wrappedJson: string, subjectId: string): Buffer {
    let { v, iv, tag, data } = JSON.parse(wrappedJson)
    let ivBuf = Buffer.from(iv, 'base64')
    let tagBuf = Buffer.from(tag, 'base64')
    if (ivBuf.length !== 12 || tagBuf.length !== 16) {
      throw new Error('Invalid wrapped DEK cryptographic parameters')
    }
    let decipher = createDecipheriv('aes-256-gcm', this.masterKey, ivBuf)
    if (v === 1) {
      decipher.setAAD(this.keyWrapAad(subjectId))
    }
    decipher.setAuthTag(tagBuf)
    return Buffer.concat([decipher.update(Buffer.from(data, 'base64')), decipher.final()])
  }

  private trackKeyBuffer(subjectId: string, keyBuffer: Buffer): void {
    let refs = this.trackedKeyBuffers.get(subjectId)
    if (!refs) {
      refs = new Set()
      this.trackedKeyBuffers.set(subjectId, refs)
    }
    for (let ref of refs) {
      if (ref.deref() === undefined) refs.delete(ref)
    }
    refs.add(new WeakRef(keyBuffer))
  }

  private untrackKeyBuffer(subjectId: string, keyBuffer: Buffer): void {
    let refs = this.trackedKeyBuffers.get(subjectId)
    if (!refs) return
    for (let ref of refs) {
      let buf = ref.deref()
      if (!buf || buf === keyBuffer) {
        refs.delete(ref)
      }
    }
    if (refs.size === 0) {
      this.trackedKeyBuffers.delete(subjectId)
    }
  }

  private zeroizeTrackedBuffers(subjectId?: string): void {
    if (subjectId) {
      let refs = this.trackedKeyBuffers.get(subjectId)
      if (!refs) return
      for (let ref of refs) {
        ref.deref()?.fill(0)
      }
      this.trackedKeyBuffers.delete(subjectId)
      return
    }
    for (let refs of this.trackedKeyBuffers.values()) {
      for (let ref of refs) {
        ref.deref()?.fill(0)
      }
    }
    this.trackedKeyBuffers.clear()
  }

  /**
   * Read-only lookup for an existing subject key (never creates a new key).
   */
  async getKey(subjectId: string): Promise<KeyRecord | null> {
    if (!subjectId || typeof subjectId !== 'string') {
      throw new Error('subjectId is required')
    }

    if (!this.pool) {
      return this.memoryKeyStore.get(subjectId) ?? null
    }

    let client = await this.pool.connect()
    try {
      let res = await client.query(
        'SELECT subject_id, key_status, algorithm, encrypted_key, key_fingerprint FROM audit_trail.crypto_shred_key WHERE subject_id = $1',
        [subjectId],
      )
      if (res.rows.length === 0) return null
      let row = res.rows[0]
      let keyBuffer: Buffer | null = null
      if (row.key_status === 'active') {
        keyBuffer = this.unwrapKey(row.encrypted_key, subjectId)
        this.trackKeyBuffer(subjectId, keyBuffer)
      }
      return {
        subjectId: row.subject_id,
        keyStatus: row.key_status,
        algorithm: row.algorithm,
        keyBuffer,
        fingerprint: row.key_fingerprint,
      }
    } finally {
      client.release()
    }
  }

  /**
   * Gets or creates a Data Encryption Key for a specific subject
   */
  async getOrCreateKey(subjectId: string): Promise<KeyRecord> {
    if (!subjectId || typeof subjectId !== 'string') {
      throw new Error('subjectId is required')
    }

    // Only use memoryKeyStore when no database pool is configured (unit tests).
    // In DB-backed multi-replica runtimes, always read authoritative key_status
    // from PostgreSQL so shredded keys are rejected immediately across all replicas.
    if (!this.pool) {
      let cached = this.memoryKeyStore.get(subjectId)
      if (cached) return cached
    }

    if (this.pool) {
      let client = await this.pool.connect()
      try {
        let fetchKey = async (): Promise<KeyRecord | null> => {
          let res = await client.query(
            'SELECT subject_id, key_status, algorithm, encrypted_key, key_fingerprint FROM audit_trail.crypto_shred_key WHERE subject_id = $1',
            [subjectId],
          )
          if (res.rows.length === 0) return null
          let row = res.rows[0]
          let keyBuffer: Buffer | null = null
          if (row.key_status === 'active') {
            keyBuffer = this.unwrapKey(row.encrypted_key, subjectId)
            this.trackKeyBuffer(subjectId, keyBuffer)
          }
          let record: KeyRecord = {
            subjectId: row.subject_id,
            keyStatus: row.key_status,
            algorithm: row.algorithm,
            keyBuffer,
            fingerprint: row.key_fingerprint,
          }
          return record
        }

        let existing = await fetchKey()
        if (existing) return existing

        // Generate new key
        let dek = randomBytes(32)
        let fingerprint = createHash('sha256').update(dek).digest('hex')
        let wrapped = this.wrapKey(dek, subjectId)
        dek.fill(0)

        await client.query(
          `INSERT INTO audit_trail.crypto_shred_key (subject_id, key_status, algorithm, encrypted_key, key_fingerprint)
           VALUES ($1, 'active', 'AES-256-GCM', $2, $3)
           ON CONFLICT (subject_id) DO NOTHING`,
          [subjectId, wrapped, fingerprint],
        )

        // Re-query using the same client (avoids pool deadlock under max=1)
        let created = await fetchKey()
        if (!created) throw new Error(`Failed to load crypto-shred key for subject ${subjectId}`)
        return created
      } finally {
        client.release()
      }
    }

    // In-memory fallback (when pool is not provided)
    let dek = randomBytes(32)
    let fingerprint = createHash('sha256').update(dek).digest('hex')
    let record: KeyRecord = {
      subjectId,
      keyStatus: 'active',
      algorithm: 'AES-256-GCM',
      keyBuffer: dek,
      fingerprint,
    }
    this.memoryKeyStore.set(subjectId, record)
    return record
  }

  /**
   * Encrypts plaintext personal data with the subject's dedicated key
   */
  async encryptField(
    subjectId: string,
    plaintext: string,
    options?: { retentionClass?: RetentionClassCode },
  ): Promise<CryptoShredPayload> {
    if (typeof plaintext !== 'string') {
      throw new Error('plaintext must be a string')
    }
    this.assertRetentionClassEligible(options?.retentionClass)

    let key = await this.getOrCreateKey(subjectId)
    if (key.keyStatus === 'shredded' || !key.keyBuffer) {
      throw new CryptoShreddedError(subjectId)
    }

    let iv = randomBytes(12)
    let ciphertext: Buffer
    let tag: Buffer
    try {
      let cipher = createCipheriv('aes-256-gcm', key.keyBuffer, iv)
      cipher.setAAD(this.fieldAad(subjectId, options?.retentionClass))
      ciphertext = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()])
      tag = cipher.getAuthTag()
    } finally {
      if (this.pool) {
        key.keyBuffer.fill(0)
        this.untrackKeyBuffer(subjectId, key.keyBuffer)
      }
    }

    return {
      enc: true,
      alg: 'AES-256-GCM',
      subjectId,
      iv: iv.toString('base64'),
      tag: tag.toString('base64'),
      ciphertext: ciphertext.toString('base64'),
      aadVersion: 1,
      ...(options?.retentionClass ? { retentionClass: options.retentionClass } : {}),
    }
  }

  /**
   * Decrypts ciphertext personal data.
   * Throws CryptoShreddedError if the subject's key has been shredded.
   */
  async decryptField(payload: CryptoShredPayload): Promise<string> {
    if (!payload || typeof payload !== 'object' || !payload.enc || payload.alg !== 'AES-256-GCM') {
      throw new Error(`Unsupported encryption payload format or algorithm: ${payload?.alg}`)
    }
    if (!payload.subjectId || !payload.iv || !payload.tag || typeof payload.ciphertext !== 'string') {
      throw new Error('Encryption payload is missing required cryptographic fields')
    }

    let key = await this.getKey(payload.subjectId)
    if (!key) {
      throw new Error(`No encryption key found for subject ${payload.subjectId}`)
    }
    if (key.keyStatus === 'shredded' || !key.keyBuffer) {
      throw new CryptoShreddedError(payload.subjectId)
    }

    try {
      let ivBuf = Buffer.from(payload.iv, 'base64')
      let tagBuf = Buffer.from(payload.tag, 'base64')
      if (ivBuf.length !== 12 || tagBuf.length !== 16) {
        throw new Error('Invalid AES-256-GCM IV or authentication tag length')
      }
      let decipher = createDecipheriv('aes-256-gcm', key.keyBuffer, ivBuf)
      if (payload.aadVersion === 1) {
        decipher.setAAD(this.fieldAad(payload.subjectId, payload.retentionClass))
      }
      decipher.setAuthTag(tagBuf)
      let decrypted = Buffer.concat([
        decipher.update(Buffer.from(payload.ciphertext, 'base64')),
        decipher.final(),
      ])
      return decrypted.toString('utf8')
    } finally {
      if (this.pool) {
        key.keyBuffer.fill(0)
        this.untrackKeyBuffer(payload.subjectId, key.keyBuffer)
      }
    }
  }

  private async finalizeShredState(
    subjectId: string,
    reason: string,
    emitAlert: boolean,
  ): Promise<void> {
    this.zeroizeTrackedBuffers(subjectId)
    if (!this.pool) {
      let existing = this.memoryKeyStore.get(subjectId)
      if (existing?.keyBuffer) {
        existing.keyBuffer.fill(0)
      }
      this.memoryKeyStore.set(subjectId, {
        subjectId,
        keyStatus: 'shredded',
        algorithm: 'AES-256-GCM',
        keyBuffer: null,
        fingerprint: 'SHREDDED',
      })
    }
    if (emitAlert && this.alerter) {
      await this.alerter.emit(
        'CRYPTO_SHRED_EXECUTED',
        'INFO',
        'CryptoShredder',
        `Personal data encryption key for subject ${subjectId} permanently shredded: ${reason}`,
        { subjectId, reason },
      )
    }
  }

  /**
   * Executes cryptographic shredding for a subject by permanently destroying their DEK.
   * After this method runs, all data previously encrypted with this subject's key
   * is mathematically impossible to decrypt, preserving WORM immutability while
   * satisfying GDPR Article 17 / PIPL Article 47.
   */
  async shredSubjectKey(
    subjectId: string,
    reason: string,
    options?: { retentionClass?: RetentionClassCode },
  ): Promise<boolean> {
    if (!reason || reason.trim().length === 0) {
      throw new Error('Shred reason is required')
    }
    this.assertRetentionClassEligible(options?.retentionClass)

    if (this.pool) {
      let client = await this.pool.connect()
      try {
        let res = await client.query('SELECT private.shred_subject_key($1, $2) as shredded', [
          subjectId,
          reason,
        ])
        let success = res.rows[0]?.shredded ?? false
        await this.finalizeShredState(subjectId, reason, success)
        return success
      } finally {
        client.release()
      }
    }

    // In-memory fallback
    let existing = this.memoryKeyStore.get(subjectId)
    if (existing?.keyStatus === 'shredded') return false
    await this.finalizeShredState(subjectId, reason, true)
    return true
  }

  /**
   * Invalidates cached keys and zeroizes their buffers in memory
   */
  invalidateCache(subjectId?: string): void {
    this.zeroizeTrackedBuffers(subjectId)
    if (subjectId) {
      let existing = this.memoryKeyStore.get(subjectId)
      if (existing?.keyBuffer) {
        existing.keyBuffer.fill(0)
      }
      this.memoryKeyStore.delete(subjectId)
    } else {
      for (let record of this.memoryKeyStore.values()) {
        if (record.keyBuffer) {
          record.keyBuffer.fill(0)
        }
      }
      this.memoryKeyStore.clear()
    }
  }
}
