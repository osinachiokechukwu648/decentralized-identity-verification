;; Credential Issuance and Verification Contract
;; Manages issuance, verification, and revocation of digital credentials

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-credential-not-found (err u102))
(define-constant err-credential-revoked (err u103))
(define-constant err-credential-expired (err u104))
(define-constant err-invalid-authority (err u105))
(define-constant err-already-exists (err u106))
(define-constant err-invalid-credential-type (err u107))

;; Data Variables
(define-data-var credential-counter uint u0)
(define-data-var authority-counter uint u0)

;; Data Maps

;; Trusted authorities who can issue credentials
(define-map trusted-authorities
    principal
    {
        name: (string-ascii 100),
        authority-type: (string-ascii 50),
        is-active: bool,
        credentials-issued: uint,
        registered-at: uint
    }
)

;; Credentials issued to users
(define-map credentials
    uint
    {
        holder: principal,
        issuer: principal,
        credential-type: (string-ascii 50),
        credential-hash: (buff 32),
        issued-at: uint,
        expires-at: uint,
        is-revoked: bool,
        revoked-at: (optional uint),
        metadata: (string-ascii 200)
    }
)

;; User credential index for quick lookup
(define-map user-credentials
    principal
    (list 50 uint)
)

;; Credential verification history
(define-map verification-history
    uint
    {
        verifier: principal,
        verified-at: uint,
        verification-result: bool
    }
)

;; Credential types registry
(define-map credential-types
    (string-ascii 50)
    {
        description: (string-ascii 200),
        validity-period: uint,
        is-active: bool
    }
)

;; Read-Only Functions

;; Get credential details
(define-read-only (get-credential (credential-id uint))
    (ok (map-get? credentials credential-id))
)

;; Get authority details
(define-read-only (get-authority (authority principal))
    (ok (map-get? trusted-authorities authority))
)

;; Get user's credentials
(define-read-only (get-user-credentials (user principal))
    (ok (default-to (list) (map-get? user-credentials user)))
)

;; Verify credential validity (requires current-height parameter)
(define-read-only (is-credential-valid (credential-id uint) (current-height uint))
    (let
        (
            (credential (unwrap! (map-get? credentials credential-id) (err err-credential-not-found)))
        )
        (ok (and
            (not (get is-revoked credential))
            (< current-height (get expires-at credential))
        ))
    )
)

;; Check if authority is trusted
(define-read-only (is-trusted-authority (authority principal))
    (match (map-get? trusted-authorities authority)
        auth-data (ok (get is-active auth-data))
        (ok false)
    )
)

;; Get credential type details
(define-read-only (get-credential-type (type-name (string-ascii 50)))
    (ok (map-get? credential-types type-name))
)

;; Get total credentials issued
(define-read-only (get-total-credentials)
    (ok (var-get credential-counter))
)

;; Get verification history
(define-read-only (get-verification-record (credential-id uint))
    (ok (map-get? verification-history credential-id))
)

;; Public Functions

;; Register a new trusted authority (owner only)
(define-public (register-authority 
    (authority principal)
    (name (string-ascii 100))
    (authority-type (string-ascii 50))
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-none (map-get? trusted-authorities authority)) err-already-exists)
        
        (map-set trusted-authorities
            authority
            {
                name: name,
                authority-type: authority-type,
                is-active: true,
                credentials-issued: u0,
                registered-at: stacks-block-height
            }
        )
        (var-set authority-counter (+ (var-get authority-counter) u1))
        (ok true)
    )
)

;; Deactivate an authority (owner only)
(define-public (deactivate-authority (authority principal))
    (let
        (
            (auth-data (unwrap! (map-get? trusted-authorities authority) err-invalid-authority))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set trusted-authorities
            authority
            (merge auth-data { is-active: false })
        )
        (ok true)
    )
)

;; Register a credential type (owner only)
(define-public (register-credential-type
    (type-name (string-ascii 50))
    (description (string-ascii 200))
    (validity-period uint)
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-none (map-get? credential-types type-name)) err-already-exists)
        
        (map-set credential-types
            type-name
            {
                description: description,
                validity-period: validity-period,
                is-active: true
            }
        )
        (ok true)
    )
)

;; Issue a new credential (trusted authority only)
(define-public (issue-credential
    (holder principal)
    (credential-type (string-ascii 50))
    (credential-hash (buff 32))
    (metadata (string-ascii 200))
)
    (let
        (
            (credential-id (+ (var-get credential-counter) u1))
            (authority-data (unwrap! (map-get? trusted-authorities tx-sender) err-not-authorized))
            (type-data (unwrap! (map-get? credential-types credential-type) err-invalid-credential-type))
            (holder-credentials (default-to (list) (map-get? user-credentials holder)))
        )
        (asserts! (get is-active authority-data) err-not-authorized)
        (asserts! (get is-active type-data) err-invalid-credential-type)
        
        ;; Create credential
        (map-set credentials
            credential-id
            {
                holder: holder,
                issuer: tx-sender,
                credential-type: credential-type,
                credential-hash: credential-hash,
                issued-at: stacks-block-height,
                expires-at: (+ stacks-block-height (get validity-period type-data)),
                is-revoked: false,
                revoked-at: none,
                metadata: metadata
            }
        )
        
        ;; Update user credentials list
        (map-set user-credentials
            holder
            (unwrap-panic (as-max-len? (append holder-credentials credential-id) u50))
        )
        
        ;; Update authority stats
        (map-set trusted-authorities
            tx-sender
            (merge authority-data { credentials-issued: (+ (get credentials-issued authority-data) u1) })
        )
        
        (var-set credential-counter credential-id)
        (ok credential-id)
    )
)

;; Revoke a credential (issuer only)
(define-public (revoke-credential (credential-id uint))
    (let
        (
            (credential (unwrap! (map-get? credentials credential-id) err-credential-not-found))
        )
        (asserts! (is-eq tx-sender (get issuer credential)) err-not-authorized)
        (asserts! (not (get is-revoked credential)) err-credential-revoked)
        
        (map-set credentials
            credential-id
            (merge credential {
                is-revoked: true,
                revoked-at: (some stacks-block-height)
            })
        )
        (ok true)
    )
)

;; Verify a credential and log verification
(define-public (verify-credential (credential-id uint))
    (let
        (
            (credential (unwrap! (map-get? credentials credential-id) err-credential-not-found))
            (is-valid (and
                (not (get is-revoked credential))
                (< stacks-block-height (get expires-at credential))
            ))
        )
        ;; Log verification attempt
        (map-set verification-history
            credential-id
            {
                verifier: tx-sender,
                verified-at: stacks-block-height,
                verification-result: is-valid
            }
        )
        
        (if is-valid
            (ok true)
            (if (get is-revoked credential)
                err-credential-revoked
                err-credential-expired
            )
        )
    )
)

;; Verify credential hash matches
(define-public (verify-credential-hash
    (credential-id uint)
    (provided-hash (buff 32))
)
    (let
        (
            (credential (unwrap! (map-get? credentials credential-id) err-credential-not-found))
        )
        (ok (is-eq (get credential-hash credential) provided-hash))
    )
)

