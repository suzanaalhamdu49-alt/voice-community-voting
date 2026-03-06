;; Voice-of-the-Community Voting Smart Contract
;; Decentralized local government policy voting with transparent auditing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u100))
(define-constant err-already-registered (err u101))
(define-constant err-not-registered (err u102))
(define-constant err-invalid-proposal (err u103))
(define-constant err-already-voted (err u104))
(define-constant err-voting-not-active (err u105))
(define-constant err-voting-still-active (err u106))
(define-constant err-quorum-not-met (err u107))
(define-constant err-invalid-citizen-status (err u108))
(define-constant err-invalid-vote-option (err u109))
(define-constant err-proposal-not-found (err u110))
(define-constant err-already-audited (err u111))
(define-constant err-not-auditor (err u112))
(define-constant err-invalid-block-height (err u113))
(define-constant err-citizen-not-active (err u114))

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var citizen-counter uint u0)
(define-data-var audit-counter uint u0)
(define-data-var quorum-percentage uint u20)
(define-data-var approval-threshold uint u51)

;; Data Maps
(define-map proposals
  uint
  {
    title: (string-ascii 200),
    description: (string-utf8 1000),
    category: (string-ascii 50),
    proposer: principal,
    start-block: uint,
    end-block: uint,
    approve-votes: uint,
    reject-votes: uint,
    abstain-votes: uint,
    total-votes: uint,
    status: (string-ascii 20),
    created-at: uint,
    finalized: bool,
    passed: bool
  }
)

(define-map citizens
  principal
  {
    registered-at: uint,
    verification-status: bool,
    reputation-score: uint,
    total-proposals: uint,
    total-votes: uint,
    role: (string-ascii 20),
    active: bool,
    last-activity: uint
  }
)

(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote-choice: (string-ascii 10),
    vote-weight: uint,
    timestamp: uint,
    block-height: uint
  }
)

(define-map audits
  uint
  {
    proposal-id: uint,
    auditor: principal,
    audit-timestamp: uint,
    findings: (string-utf8 500),
    approved: bool,
    audit-score: uint
  }
)

(define-map proposal-audited
  uint
  bool
)

;; Read-only functions
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-citizen-info (citizen principal))
  (map-get? citizens citizen)
)

(define-read-only (get-vote-record (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-audit-record (audit-id uint))
  (map-get? audits audit-id)
)

(define-read-only (is-proposal-audited (proposal-id uint))
  (default-to false (map-get? proposal-audited proposal-id))
)

(define-read-only (get-proposal-counter)
  (var-get proposal-counter)
)

(define-read-only (get-citizen-counter)
  (var-get citizen-counter)
)

(define-read-only (get-quorum-percentage)
  (var-get quorum-percentage)
)

(define-read-only (get-approval-threshold)
  (var-get approval-threshold)
)

(define-read-only (calculate-quorum (proposal-id uint))
  (let
    (
      (proposal-data (unwrap! (map-get? proposals proposal-id) (err err-proposal-not-found)))
      (total-citizens (var-get citizen-counter))
      (required-votes (/ (* total-citizens (var-get quorum-percentage)) u100))
    )
    (ok {
      total-votes: (get total-votes proposal-data),
      required-votes: required-votes,
      quorum-met: (>= (get total-votes proposal-data) required-votes)
    })
  )
)

(define-read-only (check-voting-status (proposal-id uint))
  (let
    (
      (proposal-data (unwrap! (map-get? proposals proposal-id) (err err-proposal-not-found)))
    )
    (ok {
      is-active: (and 
        (>= stacks-block-height (get start-block proposal-data))
        (<= stacks-block-height (get end-block proposal-data))
      ),
      has-started: (>= stacks-block-height (get start-block proposal-data)),
      has-ended: (> stacks-block-height (get end-block proposal-data))
    })
  )
)

(define-read-only (get-proposal-results (proposal-id uint))
  (let
    (
      (proposal-data (unwrap! (map-get? proposals proposal-id) (err err-proposal-not-found)))
      (approve-count (get approve-votes proposal-data))
      (reject-count (get reject-votes proposal-data))
      (total-count (get total-votes proposal-data))
      (approval-rate (if (> total-count u0)
        (/ (* approve-count u100) total-count)
        u0
      ))
    )
    (ok {
      approve-votes: approve-count,
      reject-votes: reject-count,
      abstain-votes: (get abstain-votes proposal-data),
      total-votes: total-count,
      approval-percentage: approval-rate,
      passed: (get passed proposal-data),
      finalized: (get finalized proposal-data)
    })
  )
)

;; Public functions
(define-public (register-citizen)
  (let
    (
      (caller tx-sender)
      (existing-citizen (map-get? citizens caller))
    )
    (asserts! (is-none existing-citizen) err-already-registered)
    (map-set citizens caller {
      registered-at: stacks-block-height,
      verification-status: true,
      reputation-score: u100,
      total-proposals: u0,
      total-votes: u0,
      role: "citizen",
      active: true,
      last-activity: stacks-block-height
    })
    (var-set citizen-counter (+ (var-get citizen-counter) u1))
    (ok true)
  )
)

(define-public (register-auditor (auditor-principal principal))
  (let
    (
      (caller tx-sender)
      (citizen-data (unwrap! (map-get? citizens auditor-principal) err-not-registered))
    )
    (asserts! (is-eq caller contract-owner) err-not-authorized)
    (asserts! (get verification-status citizen-data) err-invalid-citizen-status)
    (map-set citizens auditor-principal
      (merge citizen-data { role: "auditor" })
    )
    (ok true)
  )
)

(define-public (create-proposal 
  (title (string-ascii 200))
  (description (string-utf8 1000))
  (category (string-ascii 50))
  (voting-duration uint)
)
  (let
    (
      (caller tx-sender)
      (citizen-data (unwrap! (map-get? citizens caller) err-not-registered))
      (proposal-id (+ (var-get proposal-counter) u1))
      (start-block (+ stacks-block-height u1))
      (end-block (+ start-block voting-duration))
    )
    (asserts! (get active citizen-data) err-citizen-not-active)
    (asserts! (get verification-status citizen-data) err-invalid-citizen-status)
    (asserts! (> voting-duration u0) err-invalid-block-height)
    
    (map-set proposals proposal-id {
      title: title,
      description: description,
      category: category,
      proposer: caller,
      start-block: start-block,
      end-block: end-block,
      approve-votes: u0,
      reject-votes: u0,
      abstain-votes: u0,
      total-votes: u0,
      status: "pending",
      created-at: stacks-block-height,
      finalized: false,
      passed: false
    })
    
    (map-set citizens caller
      (merge citizen-data {
        total-proposals: (+ (get total-proposals citizen-data) u1),
        last-activity: stacks-block-height
      })
    )
    
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

(define-public (cast-vote (proposal-id uint) (vote-choice (string-ascii 10)))
  (let
    (
      (caller tx-sender)
      (citizen-data (unwrap! (map-get? citizens caller) err-not-registered))
      (proposal-data (unwrap! (map-get? proposals proposal-id) err-invalid-proposal))
      (existing-vote (map-get? votes { proposal-id: proposal-id, voter: caller }))
      (current-block stacks-block-height)
    )
    (asserts! (is-none existing-vote) err-already-voted)
    (asserts! (get active citizen-data) err-citizen-not-active)
    (asserts! (get verification-status citizen-data) err-invalid-citizen-status)
    (asserts! (>= current-block (get start-block proposal-data)) err-voting-not-active)
    (asserts! (<= current-block (get end-block proposal-data)) err-voting-not-active)
    (asserts! (or (is-eq vote-choice "approve") 
                 (or (is-eq vote-choice "reject") (is-eq vote-choice "abstain")))
              err-invalid-vote-option)
    
    (map-set votes { proposal-id: proposal-id, voter: caller } {
      vote-choice: vote-choice,
      vote-weight: u1,
      timestamp: stacks-block-height,
      block-height: current-block
    })
    
    (let
      (
        (new-approve (if (is-eq vote-choice "approve") 
          (+ (get approve-votes proposal-data) u1)
          (get approve-votes proposal-data)
        ))
        (new-reject (if (is-eq vote-choice "reject")
          (+ (get reject-votes proposal-data) u1)
          (get reject-votes proposal-data)
        ))
        (new-abstain (if (is-eq vote-choice "abstain")
          (+ (get abstain-votes proposal-data) u1)
          (get abstain-votes proposal-data)
        ))
      )
      (map-set proposals proposal-id
        (merge proposal-data {
          approve-votes: new-approve,
          reject-votes: new-reject,
          abstain-votes: new-abstain,
          total-votes: (+ (get total-votes proposal-data) u1),
          status: "active"
        })
      )
    )
    
    (map-set citizens caller
      (merge citizen-data {
        total-votes: (+ (get total-votes citizen-data) u1),
        reputation-score: (+ (get reputation-score citizen-data) u10),
        last-activity: stacks-block-height
      })
    )
    
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let
    (
      (proposal-data (unwrap! (map-get? proposals proposal-id) err-invalid-proposal))
      (current-block stacks-block-height)
      (total-citizens (var-get citizen-counter))
      (required-votes (/ (* total-citizens (var-get quorum-percentage)) u100))
      (total-votes-cast (get total-votes proposal-data))
      (approve-count (get approve-votes proposal-data))
      (approval-rate (if (> total-votes-cast u0)
        (/ (* approve-count u100) total-votes-cast)
        u0
      ))
    )
    (asserts! (not (get finalized proposal-data)) err-voting-still-active)
    (asserts! (> current-block (get end-block proposal-data)) err-voting-still-active)
    
    (let
      (
        (quorum-met (>= total-votes-cast required-votes))
        (threshold-met (>= approval-rate (var-get approval-threshold)))
        (proposal-passed (and quorum-met threshold-met))
      )
      (map-set proposals proposal-id
        (merge proposal-data {
          finalized: true,
          passed: proposal-passed,
          status: (if proposal-passed "passed" "failed")
        })
      )
      (ok { passed: proposal-passed, quorum-met: quorum-met, threshold-met: threshold-met })
    )
  )
)

(define-public (submit-audit (proposal-id uint) (findings (string-utf8 500)) (audit-score uint))
  (let
    (
      (caller tx-sender)
      (citizen-data (unwrap! (map-get? citizens caller) err-not-registered))
      (proposal-data (unwrap! (map-get? proposals proposal-id) err-invalid-proposal))
      (already-audited (is-proposal-audited proposal-id))
      (audit-id (+ (var-get audit-counter) u1))
    )
    (asserts! (is-eq (get role citizen-data) "auditor") err-not-auditor)
    (asserts! (not already-audited) err-already-audited)
    (asserts! (get finalized proposal-data) err-voting-still-active)
    (asserts! (<= audit-score u100) err-not-authorized)
    
    (map-set audits audit-id {
      proposal-id: proposal-id,
      auditor: caller,
      audit-timestamp: stacks-block-height,
      findings: findings,
      approved: (>= audit-score u70),
      audit-score: audit-score
    })
    
    (map-set proposal-audited proposal-id true)
    (var-set audit-counter audit-id)
    
    (ok audit-id)
  )
)

(define-public (deactivate-citizen (citizen principal))
  (let
    (
      (caller tx-sender)
      (citizen-data (unwrap! (map-get? citizens citizen) err-not-registered))
    )
    (asserts! (is-eq caller contract-owner) err-not-authorized)
    (map-set citizens citizen
      (merge citizen-data { active: false })
    )
    (ok true)
  )
)

(define-public (reactivate-citizen (citizen principal))
  (let
    (
      (caller tx-sender)
      (citizen-data (unwrap! (map-get? citizens citizen) err-not-registered))
    )
    (asserts! (is-eq caller contract-owner) err-not-authorized)
    (map-set citizens citizen
      (merge citizen-data { active: true, last-activity: stacks-block-height })
    )
    (ok true)
  )
)

(define-public (update-quorum-percentage (new-percentage uint))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-eq caller contract-owner) err-not-authorized)
    (asserts! (<= new-percentage u100) err-not-authorized)
    (var-set quorum-percentage new-percentage)
    (ok true)
  )
)

(define-public (update-approval-threshold (new-threshold uint))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-eq caller contract-owner) err-not-authorized)
    (asserts! (<= new-threshold u100) err-not-authorized)
    (var-set approval-threshold new-threshold)
    (ok true)
  )
)

