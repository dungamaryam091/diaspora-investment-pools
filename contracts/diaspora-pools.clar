;; Diaspora Investment Pools Smart Contract
;; Enables diaspora communities to collectively fund local infrastructure projects

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-pool-not-found (err u101))
(define-constant err-pool-already-exists (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-pool-closed (err u104))
(define-constant err-deadline-passed (err u105))
(define-constant err-funding-goal-not-met (err u106))
(define-constant err-funding-goal-met (err u107))
(define-constant err-no-contribution (err u108))
(define-constant err-already-voted (err u109))
(define-constant err-not-contributor (err u110))
(define-constant err-milestone-not-found (err u111))
(define-constant err-milestone-already-released (err u112))
(define-constant err-insufficient-votes (err u113))
(define-constant err-invalid-pool-status (err u114))
(define-constant err-below-minimum (err u115))
(define-constant err-above-maximum (err u116))
(define-constant err-transfer-failed (err u117))
(define-constant err-pool-still-active (err u118))
(define-constant err-already-refunded (err u119))

;; Pool status constants
(define-constant status-funding u1)
(define-constant status-active u2)
(define-constant status-completed u3)
(define-constant status-failed u4)

;; Data Variables
(define-data-var pool-counter uint u0)
(define-data-var milestone-counter uint u0)

;; Data Maps
(define-map pools
  uint
  {
    creator: principal,
    project-name: (string-ascii 100),
    description: (string-ascii 500),
    funding-goal: uint,
    current-balance: uint,
    min-contribution: uint,
    max-contribution: uint,
    deadline: uint,
    status: uint,
    total-contributors: uint,
    created-at: uint
  }
)

(define-map contributions
  { pool-id: uint, contributor: principal }
  {
    amount: uint,
    timestamp: uint,
    refunded: bool
  }
)

(define-map contributor-list
  { pool-id: uint, index: uint }
  principal
)

(define-map contributor-index
  { pool-id: uint, contributor: principal }
  uint
)

(define-map milestones
  { pool-id: uint, milestone-id: uint }
  {
    description: (string-ascii 200),
    release-amount: uint,
    votes-required: uint,
    current-votes: uint,
    released: bool,
    created-at: uint
  }
)

(define-map milestone-votes
  { pool-id: uint, milestone-id: uint, voter: principal }
  bool
)

(define-map pool-milestones-count
  uint
  uint
)

(define-map pool-returns
  { pool-id: uint, contributor: principal }
  uint
)

(define-map total-pool-returns
  uint
  uint
)

;; Read-only functions
(define-read-only (get-pool (pool-id uint))
  (map-get? pools pool-id)
)

(define-read-only (get-contribution (pool-id uint) (contributor principal))
  (map-get? contributions { pool-id: pool-id, contributor: contributor })
)

(define-read-only (get-milestone (pool-id uint) (milestone-id uint))
  (map-get? milestones { pool-id: pool-id, milestone-id: milestone-id })
)

(define-read-only (get-pool-count)
  (var-get pool-counter)
)

(define-read-only (get-contributor-at-index (pool-id uint) (index uint))
  (map-get? contributor-list { pool-id: pool-id, index: index })
)

(define-read-only (has-voted (pool-id uint) (milestone-id uint) (voter principal))
  (default-to false (map-get? milestone-votes { pool-id: pool-id, milestone-id: milestone-id, voter: voter }))
)

(define-read-only (get-pool-returns (pool-id uint) (contributor principal))
  (default-to u0 (map-get? pool-returns { pool-id: pool-id, contributor: contributor }))
)

(define-read-only (calculate-contribution-percentage (pool-id uint) (contributor principal))
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) (err err-pool-not-found)))
      (contribution-data (unwrap! (get-contribution pool-id contributor) (err err-no-contribution)))
      (total-balance (get current-balance pool-data))
    )
    (if (is-eq total-balance u0)
      (ok u0)
      (ok (/ (* (get amount contribution-data) u10000) total-balance))
    )
  )
)

(define-read-only (get-milestones-count (pool-id uint))
  (default-to u0 (map-get? pool-milestones-count pool-id))
)

;; Public functions
(define-public (create-pool
  (project-name (string-ascii 100))
  (description (string-ascii 500))
  (funding-goal uint)
  (min-contribution uint)
  (max-contribution uint)
  (deadline uint)
)
  (let
    (
      (new-pool-id (+ (var-get pool-counter) u1))
    )
    (asserts! (> funding-goal u0) err-invalid-amount)
    (asserts! (> deadline stacks-block-height) err-deadline-passed)
    (asserts! (<= min-contribution max-contribution) err-invalid-amount)
    (asserts! (> max-contribution u0) err-invalid-amount)
    
    (map-set pools new-pool-id
      {
        creator: tx-sender,
        project-name: project-name,
        description: description,
        funding-goal: funding-goal,
        current-balance: u0,
        min-contribution: min-contribution,
        max-contribution: max-contribution,
        deadline: deadline,
        status: status-funding,
        total-contributors: u0,
        created-at: stacks-block-height
      }
    )
    
    (var-set pool-counter new-pool-id)
    (map-set pool-milestones-count new-pool-id u0)
    (map-set total-pool-returns new-pool-id u0)
    (ok new-pool-id)
  )
)

(define-public (contribute (pool-id uint) (amount uint))
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) err-pool-not-found))
      (existing-contribution (get-contribution pool-id tx-sender))
      (current-amount (default-to u0 (get amount existing-contribution)))
      (new-total-amount (+ current-amount amount))
      (is-new-contributor (is-none existing-contribution))
    )
    (asserts! (is-eq (get status pool-data) status-funding) err-pool-closed)
    (asserts! (<= stacks-block-height (get deadline pool-data)) err-deadline-passed)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= new-total-amount (get min-contribution pool-data)) err-below-minimum)
    (asserts! (<= new-total-amount (get max-contribution pool-data)) err-above-maximum)
    
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (if is-new-contributor
      (let
        (
          (contributor-count (get total-contributors pool-data))
        )
        (map-set contributor-list
          { pool-id: pool-id, index: contributor-count }
          tx-sender
        )
        (map-set contributor-index
          { pool-id: pool-id, contributor: tx-sender }
          contributor-count
        )
        (map-set pools pool-id
          (merge pool-data {
            current-balance: (+ (get current-balance pool-data) amount),
            total-contributors: (+ contributor-count u1)
          })
        )
      )
      (map-set pools pool-id
        (merge pool-data {
          current-balance: (+ (get current-balance pool-data) amount)
        })
      )
    )
    
    (map-set contributions
      { pool-id: pool-id, contributor: tx-sender }
      {
        amount: new-total-amount,
        timestamp: stacks-block-height,
        refunded: false
      }
    )
    
    (ok true)
  )
)

(define-public (finalize-funding (pool-id uint))
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) err-pool-not-found))
    )
    (asserts! (is-eq (get status pool-data) status-funding) err-invalid-pool-status)
    (asserts! (or
      (> stacks-block-height (get deadline pool-data))
      (>= (get current-balance pool-data) (get funding-goal pool-data))
    ) err-pool-still-active)
    
    (if (>= (get current-balance pool-data) (get funding-goal pool-data))
      (begin
        (map-set pools pool-id (merge pool-data { status: status-active }))
        (ok true)
      )
      (begin
        (map-set pools pool-id (merge pool-data { status: status-failed }))
        (ok false)
      )
    )
  )
)

(define-public (withdraw-failed-contribution (pool-id uint))
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) err-pool-not-found))
      (contribution-data (unwrap! (get-contribution pool-id tx-sender) err-no-contribution))
      (refund-amount (get amount contribution-data))
    )
    (asserts! (is-eq (get status pool-data) status-failed) err-invalid-pool-status)
    (asserts! (not (get refunded contribution-data)) err-already-refunded)
    (asserts! (> refund-amount u0) err-invalid-amount)
    
    (try! (as-contract (stx-transfer? refund-amount tx-sender tx-sender)))
    
    (map-set contributions
      { pool-id: pool-id, contributor: tx-sender }
      (merge contribution-data { refunded: true })
    )
    
    (ok refund-amount)
  )
)

(define-public (add-milestone
  (pool-id uint)
  (description (string-ascii 200))
  (release-amount uint)
  (votes-required uint)
)
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) err-pool-not-found))
      (current-milestones (get-milestones-count pool-id))
      (new-milestone-id (+ current-milestones u1))
    )
    (asserts! (is-eq tx-sender (get creator pool-data)) err-owner-only)
    (asserts! (is-eq (get status pool-data) status-active) err-invalid-pool-status)
    (asserts! (> release-amount u0) err-invalid-amount)
    (asserts! (> votes-required u0) err-invalid-amount)
    
    (map-set milestones
      { pool-id: pool-id, milestone-id: new-milestone-id }
      {
        description: description,
        release-amount: release-amount,
        votes-required: votes-required,
        current-votes: u0,
        released: false,
        created-at: stacks-block-height
      }
    )
    
    (map-set pool-milestones-count pool-id new-milestone-id)
    (ok new-milestone-id)
  )
)

(define-public (vote-on-milestone (pool-id uint) (milestone-id uint))
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) err-pool-not-found))
      (milestone-data (unwrap! (get-milestone pool-id milestone-id) err-milestone-not-found))
      (contribution-data (unwrap! (get-contribution pool-id tx-sender) err-not-contributor))
    )
    (asserts! (is-eq (get status pool-data) status-active) err-invalid-pool-status)
    (asserts! (not (get released milestone-data)) err-milestone-already-released)
    (asserts! (not (has-voted pool-id milestone-id tx-sender)) err-already-voted)
    
    (map-set milestone-votes
      { pool-id: pool-id, milestone-id: milestone-id, voter: tx-sender }
      true
    )
    
    (map-set milestones
      { pool-id: pool-id, milestone-id: milestone-id }
      (merge milestone-data { current-votes: (+ (get current-votes milestone-data) u1) })
    )
    
    (ok true)
  )
)

(define-public (release-milestone-funds (pool-id uint) (milestone-id uint) (recipient principal))
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) err-pool-not-found))
      (milestone-data (unwrap! (get-milestone pool-id milestone-id) err-milestone-not-found))
      (release-amount (get release-amount milestone-data))
    )
    (asserts! (is-eq tx-sender (get creator pool-data)) err-owner-only)
    (asserts! (is-eq (get status pool-data) status-active) err-invalid-pool-status)
    (asserts! (not (get released milestone-data)) err-milestone-already-released)
    (asserts! (>= (get current-votes milestone-data) (get votes-required milestone-data)) err-insufficient-votes)
    (asserts! (>= (get current-balance pool-data) release-amount) err-invalid-amount)
    
    (try! (as-contract (stx-transfer? release-amount tx-sender recipient)))
    
    (map-set milestones
      { pool-id: pool-id, milestone-id: milestone-id }
      (merge milestone-data { released: true })
    )
    
    (map-set pools pool-id
      (merge pool-data { current-balance: (- (get current-balance pool-data) release-amount) })
    )
    
    (ok true)
  )
)

(define-public (add-returns (pool-id uint) (return-amount uint))
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) err-pool-not-found))
      (current-returns (default-to u0 (map-get? total-pool-returns pool-id)))
    )
    (asserts! (is-eq tx-sender (get creator pool-data)) err-owner-only)
    (asserts! (> return-amount u0) err-invalid-amount)
    
    (try! (stx-transfer? return-amount tx-sender (as-contract tx-sender)))
    
    (map-set total-pool-returns pool-id (+ current-returns return-amount))
    (ok true)
  )
)

(define-public (claim-returns (pool-id uint))
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) err-pool-not-found))
      (contribution-data (unwrap! (get-contribution pool-id tx-sender) err-no-contribution))
      (total-returns (default-to u0 (map-get? total-pool-returns pool-id)))
      (already-claimed (get-pool-returns pool-id tx-sender))
      (contribution-percentage (unwrap! (calculate-contribution-percentage pool-id tx-sender) err-invalid-amount))
      (entitled-returns (/ (* total-returns contribution-percentage) u10000))
      (claimable-amount (- entitled-returns already-claimed))
    )
    (asserts! (> claimable-amount u0) err-invalid-amount)
    
    (try! (as-contract (stx-transfer? claimable-amount tx-sender tx-sender)))
    
    (map-set pool-returns
      { pool-id: pool-id, contributor: tx-sender }
      entitled-returns
    )
    
    (ok claimable-amount)
  )
)

(define-public (close-pool (pool-id uint))
  (let
    (
      (pool-data (unwrap! (get-pool pool-id) err-pool-not-found))
    )
    (asserts! (is-eq tx-sender (get creator pool-data)) err-owner-only)
    (asserts! (or
      (is-eq (get status pool-data) status-active)
      (is-eq (get status pool-data) status-failed)
    ) err-invalid-pool-status)
    
    (map-set pools pool-id (merge pool-data { status: status-completed }))
    (ok true)
  )
)

;; title: diaspora-pools
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

