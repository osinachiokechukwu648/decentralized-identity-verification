;; Reputation and Trust Scoring Contract
;; Manages reputation scores, trust metrics, and reputation staking

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-authorized (err u201))
(define-constant err-insufficient-balance (err u202))
(define-constant err-invalid-score (err u203))
(define-constant err-score-not-found (err u204))
(define-constant err-already-staked (err u205))
(define-constant err-no-stake-found (err u206))
(define-constant err-stake-locked (err u207))
(define-constant err-invalid-sector (err u208))

(define-constant min-reputation-score u0)
(define-constant max-reputation-score u1000)
(define-constant initial-reputation u500)
(define-constant stake-lock-period u144) ;; ~24 hours in blocks

;; Data Variables
(define-data-var total-users uint u0)
(define-data-var total-staked uint u0)

;; Data Maps

;; User reputation profiles
(define-map reputation-profiles
    principal
    {
        overall-score: uint,
        total-verifications: uint,
        positive-interactions: uint,
        negative-interactions: uint,
        account-age: uint,
        last-updated: uint
    }
)

;; Sector-specific reputation scores
(define-map sector-scores
    { user: principal, sector: (string-ascii 50) }
    {
        score: uint,
        interactions: uint,
        success-rate: uint,
        last-activity: uint
    }
)

;; Reputation staking for trust building
(define-map reputation-stakes
    principal
    {
        staked-amount: uint,
        staked-at: uint,
        lock-until: uint,
        earnings: uint
    }
)

;; Transaction history for reputation calculation
(define-map transaction-history
    { user: principal, transaction-id: uint }
    {
        counterparty: principal,
        transaction-type: (string-ascii 50),
        outcome: bool,
        value: uint,
        timestamp: uint
    }
)

;; Reputation endorsements from other users
(define-map endorsements
    { endorser: principal, endorsed: principal }
    {
        endorsement-score: uint,
        endorsement-type: (string-ascii 50),
        created-at: uint,
        is-active: bool
    }
)

;; Sector registry
(define-map sectors
    (string-ascii 50)
    {
        description: (string-ascii 200),
        weight: uint,
        is-active: bool
    }
)

;; User transaction counter
(define-map user-transaction-count
    principal
    uint
)

;; Read-Only Functions

;; Get user's overall reputation
(define-read-only (get-reputation (user principal))
    (ok (map-get? reputation-profiles user))
)

;; Get sector-specific score
(define-read-only (get-sector-score (user principal) (sector (string-ascii 50)))
    (ok (map-get? sector-scores { user: user, sector: sector }))
)

;; Get stake information
(define-read-only (get-stake (user principal))
    (ok (map-get? reputation-stakes user))
)

;; Check if user can unstake (requires current-height parameter)
(define-read-only (can-unstake (user principal) (current-height uint))
    (match (map-get? reputation-stakes user)
        stake-data (ok (>= current-height (get lock-until stake-data)))
        (ok false)
    )
)

;; Get endorsement details
(define-read-only (get-endorsement (endorser principal) (endorsed principal))
    (ok (map-get? endorsements { endorser: endorser, endorsed: endorsed }))
)

;; Get sector information
(define-read-only (get-sector (sector-name (string-ascii 50)))
    (ok (map-get? sectors sector-name))
)

;; Calculate trust score based on multiple factors
(define-read-only (calculate-trust-score (user principal))
    (let
        (
            (profile (default-to
                {
                    overall-score: initial-reputation,
                    total-verifications: u0,
                    positive-interactions: u0,
                    negative-interactions: u0,
                    account-age: u0,
                    last-updated: u0
                }
                (map-get? reputation-profiles user)
            ))
            (stake (map-get? reputation-stakes user))
        )
        (ok (+ 
            (get overall-score profile)
            (if (is-some stake)
                (/ (get staked-amount (unwrap-panic stake)) u10)
                u0
            )
        ))
    )
)

;; Get total platform statistics
(define-read-only (get-platform-stats)
    (ok {
        total-users: (var-get total-users),
        total-staked: (var-get total-staked)
    })
)

;; Public Functions

;; Initialize reputation profile
(define-public (initialize-reputation)
    (let
        (
            (existing-profile (map-get? reputation-profiles tx-sender))
        )
        (asserts! (is-none existing-profile) err-already-staked)
        
        (map-set reputation-profiles
            tx-sender
            {
                overall-score: initial-reputation,
                total-verifications: u0,
                positive-interactions: u0,
                negative-interactions: u0,
                account-age: stacks-block-height,
                last-updated: stacks-block-height
            }
        )
        (var-set total-users (+ (var-get total-users) u1))
        (ok true)
    )
)

;; Register a new sector (owner only)
(define-public (register-sector
    (sector-name (string-ascii 50))
    (description (string-ascii 200))
    (weight uint)
)
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set sectors
            sector-name
            {
                description: description,
                weight: weight,
                is-active: true
            }
        )
        (ok true)
    )
)

;; Update reputation score (authorized only)
(define-public (update-reputation
    (user principal)
    (score-delta int)
    (is-positive bool)
)
    (let
        (
            (profile (unwrap! (map-get? reputation-profiles user) err-score-not-found))
            (current-score (get overall-score profile))
            (new-score (if is-positive
                (if (> (+ current-score (to-uint score-delta)) max-reputation-score)
                    max-reputation-score
                    (+ current-score (to-uint score-delta))
                )
                (if (< (- current-score (to-uint (* score-delta -1))) min-reputation-score)
                    min-reputation-score
                    (- current-score (to-uint (* score-delta -1)))
                )
            ))
        )
        (map-set reputation-profiles
            user
            (merge profile {
                overall-score: new-score,
                positive-interactions: (if is-positive
                    (+ (get positive-interactions profile) u1)
                    (get positive-interactions profile)
                ),
                negative-interactions: (if is-positive
                    (get negative-interactions profile)
                    (+ (get negative-interactions profile) u1)
                ),
                last-updated: stacks-block-height
            })
        )
        (ok new-score)
    )
)

;; Update sector-specific score
(define-public (update-sector-score
    (user principal)
    (sector (string-ascii 50))
    (score uint)
    (success bool)
)
    (let
        (
            (sector-info (unwrap! (map-get? sectors sector) err-invalid-sector))
            (current (default-to
                { score: initial-reputation, interactions: u0, success-rate: u100, last-activity: stacks-block-height }
                (map-get? sector-scores { user: user, sector: sector })
            ))
            (new-interactions (+ (get interactions current) u1))
            (new-success-rate (if success
                (/ (* (+ (* (get success-rate current) (get interactions current)) u100) u100) new-interactions)
                (/ (* (get success-rate current) (get interactions current)) new-interactions)
            ))
        )
        (asserts! (get is-active sector-info) err-invalid-sector)
        
        (map-set sector-scores
            { user: user, sector: sector }
            {
                score: score,
                interactions: new-interactions,
                success-rate: new-success-rate,
                last-activity: stacks-block-height
            }
        )
        (ok true)
    )
)

;; Stake reputation tokens
(define-public (stake-reputation (amount uint))
    (let
        (
            (existing-stake (map-get? reputation-stakes tx-sender))
        )
        (asserts! (is-none existing-stake) err-already-staked)
        (asserts! (> amount u0) err-insufficient-balance)
        
        (map-set reputation-stakes
            tx-sender
            {
                staked-amount: amount,
                staked-at: stacks-block-height,
                lock-until: (+ stacks-block-height stake-lock-period),
                earnings: u0
            }
        )
        (var-set total-staked (+ (var-get total-staked) amount))
        (ok true)
    )
)

;; Unstake reputation tokens
(define-public (unstake-reputation)
    (let
        (
            (stake (unwrap! (map-get? reputation-stakes tx-sender) err-no-stake-found))
        )
        (asserts! (>= stacks-block-height (get lock-until stake)) err-stake-locked)
        
        (map-delete reputation-stakes tx-sender)
        (var-set total-staked (- (var-get total-staked) (get staked-amount stake)))
        (ok (get staked-amount stake))
    )
)

;; Create endorsement
(define-public (endorse-user
    (endorsed principal)
    (endorsement-score uint)
    (endorsement-type (string-ascii 50))
)
    (let
        (
            (endorser-profile (unwrap! (map-get? reputation-profiles tx-sender) err-not-authorized))
        )
        (asserts! (not (is-eq tx-sender endorsed)) err-not-authorized)
        (asserts! (<= endorsement-score u100) err-invalid-score)
        (asserts! (>= (get overall-score endorser-profile) u600) err-not-authorized)
        
        (map-set endorsements
            { endorser: tx-sender, endorsed: endorsed }
            {
                endorsement-score: endorsement-score,
                endorsement-type: endorsement-type,
                created-at: stacks-block-height,
                is-active: true
            }
        )
        (ok true)
    )
)

;; Record transaction for reputation
(define-public (record-transaction
    (counterparty principal)
    (transaction-type (string-ascii 50))
    (outcome bool)
    (value uint)
)
    (let
        (
            (tx-count (default-to u0 (map-get? user-transaction-count tx-sender)))
            (new-tx-id (+ tx-count u1))
        )
        (map-set transaction-history
            { user: tx-sender, transaction-id: new-tx-id }
            {
                counterparty: counterparty,
                transaction-type: transaction-type,
                outcome: outcome,
                value: value,
                timestamp: stacks-block-height
            }
        )
        (map-set user-transaction-count tx-sender new-tx-id)
        (ok new-tx-id)
    )
)

