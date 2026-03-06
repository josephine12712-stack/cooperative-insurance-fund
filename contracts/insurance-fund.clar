;; Cooperative Insurance Fund Smart Contract
;; A decentralized mutual insurance system with member contributions and democratic claim voting

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-member (err u101))
(define-constant err-already-member (err u102))
(define-constant err-insufficient-premium (err u103))
(define-constant err-claim-not-found (err u104))
(define-constant err-invalid-claim-amount (err u105))
(define-constant err-already-voted (err u106))
(define-constant err-voting-closed (err u107))
(define-constant err-claim-not-approved (err u108))
(define-constant err-insufficient-funds (err u109))
(define-constant err-claim-already-paid (err u110))
(define-constant err-invalid-status (err u111))
(define-constant err-voting-in-progress (err u112))
(define-constant err-unauthorized (err u113))
(define-constant err-paused (err u114))

;; Data Variables
(define-data-var fund-balance uint u0)
(define-data-var total-members uint u0)
(define-data-var claim-counter uint u0)
(define-data-var minimum-premium uint u1000000) ;; 1 STX in microSTX
(define-data-var voting-period uint u1440) ;; blocks (~10 days)
(define-data-var approval-threshold uint u60) ;; 60% approval needed
(define-data-var max-claim-amount uint u100000000) ;; 100 STX max
(define-data-var paused bool false)
(define-data-var total-premiums-collected uint u0)
(define-data-var total-claims-paid uint u0)

;; Data Maps
(define-map members
  principal
  {
    is-active: bool,
    join-block: uint,
    total-premiums-paid: uint,
    claims-submitted: uint,
    claims-approved: uint,
    last-premium-block: uint
  }
)

(define-map claims
  uint
  {
    claimant: principal,
    amount: uint,
    description: (string-ascii 500),
    submission-block: uint,
    voting-end-block: uint,
    status: (string-ascii 20),
    votes-for: uint,
    votes-against: uint,
    total-voters: uint,
    paid: bool
  }
)

(define-map claim-votes
  { claim-id: uint, voter: principal }
  { vote: bool, block-height: uint }
)

(define-map member-vote-history
  principal
  { total-votes-cast: uint, last-vote-block: uint }
)

;; Private Functions
(define-private (is-member (account principal))
  (match (map-get? members account)
    member (get is-active member)
    false
  )
)

(define-private (has-voted (claim-id uint) (voter principal))
  (is-some (map-get? claim-votes { claim-id: claim-id, voter: voter }))
)

(define-private (calculate-approval-rate (votes-for uint) (total-votes uint))
  (if (is-eq total-votes u0)
    u0
    (/ (* votes-for u100) total-votes)
  )
)

(define-private (is-claim-approved (claim-id uint))
  (match (map-get? claims claim-id)
    claim
    (let
      (
        (approval-rate (calculate-approval-rate (get votes-for claim) (get total-voters claim)))
      )
      (>= approval-rate (var-get approval-threshold))
    )
    false
  )
)

(define-private (update-member-stats (member principal) (premium-amount uint) (current-block uint))
  (match (map-get? members member)
    current-data
    (map-set members member
      (merge current-data
        {
          total-premiums-paid: (+ (get total-premiums-paid current-data) premium-amount),
          last-premium-block: current-block
        }
      )
    )
    false
  )
)

;; Read-only Functions
(define-read-only (get-fund-balance)
  (ok (var-get fund-balance))
)

(define-read-only (get-total-members)
  (ok (var-get total-members))
)

(define-read-only (get-member-info (account principal))
  (ok (map-get? members account))
)

(define-read-only (get-claim-info (claim-id uint))
  (ok (map-get? claims claim-id))
)

(define-read-only (get-vote-info (claim-id uint) (voter principal))
  (ok (map-get? claim-votes { claim-id: claim-id, voter: voter }))
)

(define-read-only (get-minimum-premium)
  (ok (var-get minimum-premium))
)

(define-read-only (get-voting-period)
  (ok (var-get voting-period))
)

(define-read-only (get-approval-threshold)
  (ok (var-get approval-threshold))
)

(define-read-only (get-max-claim-amount)
  (ok (var-get max-claim-amount))
)

(define-read-only (is-contract-paused)
  (ok (var-get paused))
)

(define-read-only (get-fund-statistics)
  (ok {
    balance: (var-get fund-balance),
    total-members: (var-get total-members),
    total-claims: (var-get claim-counter),
    total-premiums: (var-get total-premiums-collected),
    total-paid: (var-get total-claims-paid)
  })
)

(define-read-only (check-member-status (account principal))
  (ok (is-member account))
)

(define-read-only (get-claim-voting-status (claim-id uint) (current-block uint))
  (match (map-get? claims claim-id)
    claim
    (ok {
      votes-for: (get votes-for claim),
      votes-against: (get votes-against claim),
      total-voters: (get total-voters claim),
      approval-rate: (calculate-approval-rate (get votes-for claim) (get total-voters claim)),
      is-approved: (is-claim-approved claim-id),
      voting-ended: (>= current-block (get voting-end-block claim))
    })
    (err err-claim-not-found)
  )
)

;; Public Functions
(define-public (join-fund (premium-amount uint))
  (begin
    (asserts! (not (var-get paused)) err-paused)
    (asserts! (not (is-member tx-sender)) err-already-member)
    (asserts! (>= premium-amount (var-get minimum-premium)) err-insufficient-premium)
    
    (try! (stx-transfer? premium-amount tx-sender (as-contract tx-sender)))
    
    (map-set members tx-sender
      {
        is-active: true,
        join-block: stacks-block-height,
        total-premiums-paid: premium-amount,
        claims-submitted: u0,
        claims-approved: u0,
        last-premium-block: stacks-block-height
      }
    )
    
    (var-set fund-balance (+ (var-get fund-balance) premium-amount))
    (var-set total-members (+ (var-get total-members) u1))
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) premium-amount))
    
    (ok true)
  )
)

(define-public (pay-additional-premium (premium-amount uint))
  (begin
    (asserts! (not (var-get paused)) err-paused)
    (asserts! (is-member tx-sender) err-not-member)
    (asserts! (> premium-amount u0) err-insufficient-premium)
    
    (try! (stx-transfer? premium-amount tx-sender (as-contract tx-sender)))
    (update-member-stats tx-sender premium-amount stacks-block-height)
    
    (var-set fund-balance (+ (var-get fund-balance) premium-amount))
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) premium-amount))
    
    (ok true)
  )
)

(define-public (submit-claim (amount uint) (description (string-ascii 500)))
  (let
    (
      (new-claim-id (+ (var-get claim-counter) u1))
    )
    (asserts! (not (var-get paused)) err-paused)
    (asserts! (is-member tx-sender) err-not-member)
    (asserts! (and (> amount u0) (<= amount (var-get max-claim-amount))) err-invalid-claim-amount)
    
    (map-set claims new-claim-id
      {
        claimant: tx-sender,
        amount: amount,
        description: description,
        submission-block: stacks-block-height,
        voting-end-block: (+ stacks-block-height (var-get voting-period)),
        status: "pending",
        votes-for: u0,
        votes-against: u0,
        total-voters: u0,
        paid: false
      }
    )
    
    (match (map-get? members tx-sender)
      member-data
      (map-set members tx-sender
        (merge member-data
          { claims-submitted: (+ (get claims-submitted member-data) u1) }
        )
      )
      false
    )
    
    (var-set claim-counter new-claim-id)
    (ok new-claim-id)
  )
)

(define-public (vote-on-claim (claim-id uint) (vote-for bool))
  (begin
    (asserts! (not (var-get paused)) err-paused)
    (asserts! (is-member tx-sender) err-not-member)
    (asserts! (not (has-voted claim-id tx-sender)) err-already-voted)
    
    (match (map-get? claims claim-id)
      claim
      (begin
        (asserts! (< stacks-block-height (get voting-end-block claim)) err-voting-closed)
        (asserts! (not (is-eq (get claimant claim) tx-sender)) err-unauthorized)
        
        (map-set claim-votes
          { claim-id: claim-id, voter: tx-sender }
          { vote: vote-for, block-height: stacks-block-height }
        )
        
        (map-set claims claim-id
          (merge claim
            {
              votes-for: (if vote-for (+ (get votes-for claim) u1) (get votes-for claim)),
              votes-against: (if vote-for (get votes-against claim) (+ (get votes-against claim) u1)),
              total-voters: (+ (get total-voters claim) u1)
            }
          )
        )
        
        (match (map-get? member-vote-history tx-sender)
          history
          (map-set member-vote-history tx-sender
            {
              total-votes-cast: (+ (get total-votes-cast history) u1),
              last-vote-block: stacks-block-height
            }
          )
          (map-set member-vote-history tx-sender
            {
              total-votes-cast: u1,
              last-vote-block: stacks-block-height
            }
          )
        )
        
        (ok true)
      )
      err-claim-not-found
    )
  )
)

(define-public (finalize-claim (claim-id uint))
  (begin
    (match (map-get? claims claim-id)
      claim
      (begin
        (asserts! (not (var-get paused)) err-paused)
        (asserts! (>= stacks-block-height (get voting-end-block claim)) err-voting-in-progress)
        (asserts! (not (get paid claim)) err-claim-already-paid)
        
        (if (is-claim-approved claim-id)
          (begin
            (asserts! (<= (get amount claim) (var-get fund-balance)) err-insufficient-funds)
            
            (try! (as-contract (stx-transfer? (get amount claim) tx-sender (get claimant claim))))
            
            (map-set claims claim-id
              (merge claim { status: "approved", paid: true })
            )
            
            (match (map-get? members (get claimant claim))
              member-data
              (map-set members (get claimant claim)
                (merge member-data
                  { claims-approved: (+ (get claims-approved member-data) u1) }
                )
              )
              false
            )
            
            (var-set fund-balance (- (var-get fund-balance) (get amount claim)))
            (var-set total-claims-paid (+ (var-get total-claims-paid) (get amount claim)))
            
            (ok true)
          )
          (begin
            (map-set claims claim-id
              (merge claim { status: "rejected" })
            )
            (ok false)
          )
        )
      )
      err-claim-not-found
    )
  )
)

;; Admin Functions
(define-public (set-minimum-premium (new-minimum uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set minimum-premium new-minimum)
    (ok true)
  )
)

(define-public (set-voting-period (new-period uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set voting-period new-period)
    (ok true)
  )
)

(define-public (set-approval-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (> new-threshold u0) (<= new-threshold u100)) err-invalid-status)
    (var-set approval-threshold new-threshold)
    (ok true)
  )
)

(define-public (set-max-claim-amount (new-max uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set max-claim-amount new-max)
    (ok true)
  )
)

(define-public (toggle-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set paused (not (var-get paused)))
    (ok (var-get paused))
  )
)

(define-public (deactivate-member (member principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? members member)
      member-data
      (begin
        (map-set members member
          (merge member-data { is-active: false })
        )
        (ok true)
      )
      err-not-member
    )
  )
)

