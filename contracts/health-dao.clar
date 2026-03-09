;; HealthDAO - Blockchain Public Health DAO Smart Contract
;; A decentralized autonomous organization for funding community clinics and public health initiatives

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-voted (err u102))
(define-constant err-proposal-not-active (err u103))
(define-constant err-insufficient-funds (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-clinic-not-registered (err u107))
(define-constant err-milestone-not-found (err u108))
(define-constant err-voting-period-ended (err u109))
(define-constant err-already-registered (err u110))

;; Data Variables
(define-data-var next-proposal-id uint u1)
(define-data-var next-clinic-id uint u1)
(define-data-var next-milestone-id uint u1)
(define-data-var treasury-balance uint u0)
(define-data-var min-proposal-threshold uint u1000000) ;; 1 STX in microSTX
(define-data-var voting-period uint u1000) ;; blocks
(define-data-var proposal-deposit uint u100000) ;; 0.1 STX in microSTX

;; Data Maps
(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    clinic-id: uint,
    title: (string-ascii 100),
    description: (string-ascii 500),
    funding-amount: uint,
    status: (string-ascii 20),
    votes-for: uint,
    votes-against: uint,
    start-block: uint,
    end-block: uint,
    created-at: uint,
    executed: bool
  }
)

(define-map clinics
  { clinic-id: uint }
  {
    name: (string-ascii 100),
    owner: principal,
    location: (string-ascii 200),
    description: (string-ascii 500),
    verified: bool,
    total-funded: uint,
    reputation-score: uint,
    registration-date: uint,
    active: bool
  }
)

(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote: bool, ;; true for yes, false for no
    voting-power: uint,
    timestamp: uint
  }
)

(define-map milestones
  { milestone-id: uint }
  {
    proposal-id: uint,
    clinic-id: uint,
    description: (string-ascii 300),
    funding-amount: uint,
    completed: bool,
    verified: bool,
    completion-date: uint,
    verifier: (optional principal)
  }
)

(define-map user-balances
  { user: principal }
  { balance: uint }
)

(define-map clinic-milestones
  { clinic-id: uint, milestone-index: uint }
  { milestone-id: uint }
)

(define-map proposal-milestones
  { proposal-id: uint }
  { milestone-count: uint }
)

;; Helper Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (max-uint (a uint) (b uint))
  (if (>= a b) a b)
)

(define-private (min-uint (a uint) (b uint))
  (if (<= a b) a b)
)

(define-private (get-user-balance (user principal))
  (default-to u0 (get balance (map-get? user-balances { user: user })))
)

(define-private (update-user-balance (user principal) (new-balance uint))
  (map-set user-balances { user: user } { balance: new-balance })
)

(define-private (transfer-from-treasury (amount uint) (recipient principal))
  (let
    ((current-treasury (var-get treasury-balance)))
    (if (>= current-treasury amount)
      (begin
        (var-set treasury-balance (- current-treasury amount))
        (update-user-balance recipient (+ (get-user-balance recipient) amount))
        (ok true)
      )
      err-insufficient-funds
    )
  )
)

;; Public Functions

;; Register a new clinic
(define-public (register-clinic (name (string-ascii 100)) (location (string-ascii 200)) (description (string-ascii 500)))
  (let
    ((clinic-id (var-get next-clinic-id)))
    (map-set clinics
      { clinic-id: clinic-id }
      {
        name: name,
        owner: tx-sender,
        location: location,
        description: description,
        verified: false,
        total-funded: u0,
        reputation-score: u50, ;; Start with neutral reputation
        registration-date: stacks-block-height,
        active: true
      }
    )
    (var-set next-clinic-id (+ clinic-id u1))
    (ok clinic-id)
  )
)

;; Submit a funding proposal
(define-public (submit-proposal 
  (clinic-id uint) 
  (title (string-ascii 100)) 
  (description (string-ascii 500)) 
  (funding-amount uint)
)
  (let
    (
      (proposal-id (var-get next-proposal-id))
      (clinic-data (map-get? clinics { clinic-id: clinic-id }))
      (user-balance (get-user-balance tx-sender))
      (deposit (var-get proposal-deposit))
    )
    (asserts! (is-some clinic-data) err-clinic-not-registered)
    (asserts! (>= user-balance deposit) err-insufficient-funds)
    (asserts! (> funding-amount u0) err-invalid-amount)
    
    ;; Deduct proposal deposit
    (update-user-balance tx-sender (- user-balance deposit))
    (var-set treasury-balance (+ (var-get treasury-balance) deposit))
    
    ;; Create proposal
    (map-set proposals
      { proposal-id: proposal-id }
      {
        proposer: tx-sender,
        clinic-id: clinic-id,
        title: title,
        description: description,
        funding-amount: funding-amount,
        status: "active",
        votes-for: u0,
        votes-against: u0,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height (var-get voting-period)),
        created-at: stacks-block-height,
        executed: false
      }
    )
    
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let
    (
      (proposal-data (map-get? proposals { proposal-id: proposal-id }))
      (existing-vote (map-get? votes { proposal-id: proposal-id, voter: tx-sender }))
      (user-balance (get-user-balance tx-sender))
    )
    (asserts! (is-some proposal-data) err-not-found)
    (asserts! (is-none existing-vote) err-already-voted)
    
    (let
      ((proposal (unwrap! proposal-data err-not-found)))
      (asserts! (is-eq (get status proposal) "active") err-proposal-not-active)
      (asserts! (<= stacks-block-height (get end-block proposal)) err-voting-period-ended)
      
      ;; Record vote
      (map-set votes
        { proposal-id: proposal-id, voter: tx-sender }
        {
          vote: vote,
          voting-power: (max-uint u1 user-balance), ;; Minimum voting power of 1
          timestamp: stacks-block-height
        }
      )
      
      ;; Update proposal vote counts
      (if vote
        (map-set proposals
          { proposal-id: proposal-id }
          (merge proposal { votes-for: (+ (get votes-for proposal) (max-uint u1 user-balance)) })
        )
        (map-set proposals
          { proposal-id: proposal-id }
          (merge proposal { votes-against: (+ (get votes-against proposal) (max-uint u1 user-balance)) })
        )
      )
      
      (ok true)
    )
  )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
  (let
    ((proposal-data (map-get? proposals { proposal-id: proposal-id })))
    (asserts! (is-some proposal-data) err-not-found)
    
    (let
      ((proposal (unwrap! proposal-data err-not-found)))
      (asserts! (is-eq (get status proposal) "active") err-proposal-not-active)
      (asserts! (> stacks-block-height (get end-block proposal)) err-voting-period-ended)
      (asserts! (not (get executed proposal)) err-unauthorized)
      (asserts! (> (get votes-for proposal) (get votes-against proposal)) err-unauthorized)
      
      ;; Update proposal status
      (map-set proposals
        { proposal-id: proposal-id }
        (merge proposal { 
          status: "approved", 
          executed: true 
        })
      )
      
      ;; Create initial milestone
      (try! (create-milestone 
        proposal-id 
        (get clinic-id proposal) 
        "Initial funding milestone" 
        (get funding-amount proposal)
      ))
      
      (ok true)
    )
  )
)

;; Create milestone for approved proposal
(define-public (create-milestone (proposal-id uint) (clinic-id uint) (description (string-ascii 300)) (funding-amount uint))
  (let
    (
      (milestone-id (var-get next-milestone-id))
      (proposal-data (map-get? proposals { proposal-id: proposal-id }))
    )
    (asserts! (is-some proposal-data) err-not-found)
    (asserts! (or (is-contract-owner) (is-eq tx-sender (get proposer (unwrap! proposal-data err-not-found)))) err-unauthorized)
    
    (map-set milestones
      { milestone-id: milestone-id }
      {
        proposal-id: proposal-id,
        clinic-id: clinic-id,
        description: description,
        funding-amount: funding-amount,
        completed: false,
        verified: false,
        completion-date: u0,
        verifier: none
      }
    )
    
    (var-set next-milestone-id (+ milestone-id u1))
    (ok milestone-id)
  )
)

;; Complete milestone and request verification
(define-public (complete-milestone (milestone-id uint))
  (let
    ((milestone-data (map-get? milestones { milestone-id: milestone-id })))
    (asserts! (is-some milestone-data) err-milestone-not-found)
    
    (let
      ((milestone (unwrap! milestone-data err-milestone-not-found))
       (clinic-data (map-get? clinics { clinic-id: (get clinic-id milestone) })))
      (asserts! (is-some clinic-data) err-clinic-not-registered)
      (asserts! (is-eq tx-sender (get owner (unwrap! clinic-data err-clinic-not-registered))) err-unauthorized)
      (asserts! (not (get completed milestone)) err-unauthorized)
      
      (map-set milestones
        { milestone-id: milestone-id }
        (merge milestone { 
          completed: true,
          completion-date: stacks-block-height
        })
      )
      
      (ok true)
    )
  )
)

;; Verify milestone completion and release funds
(define-public (verify-and-release-funds (milestone-id uint))
  (let
    ((milestone-data (map-get? milestones { milestone-id: milestone-id })))
    (asserts! (is-some milestone-data) err-milestone-not-found)
    (asserts! (is-contract-owner) err-owner-only)
    
    (let
      (
        (milestone (unwrap! milestone-data err-milestone-not-found))
        (clinic-data (map-get? clinics { clinic-id: (get clinic-id milestone) }))
      )
      (asserts! (is-some clinic-data) err-clinic-not-registered)
      (asserts! (get completed milestone) err-unauthorized)
      (asserts! (not (get verified milestone)) err-unauthorized)
      
      ;; Verify milestone and release funds
      (map-set milestones
        { milestone-id: milestone-id }
        (merge milestone { 
          verified: true,
          verifier: (some tx-sender)
        })
      )
      
      ;; Transfer funds to clinic owner
      (let
        ((clinic (unwrap! clinic-data err-clinic-not-registered)))
        (try! (transfer-from-treasury (get funding-amount milestone) (get owner clinic)))
        
        ;; Update clinic total funded amount
        (map-set clinics
          { clinic-id: (get clinic-id milestone) }
          (merge clinic { 
            total-funded: (+ (get total-funded clinic) (get funding-amount milestone)),
            reputation-score: (min-uint u100 (+ (get reputation-score clinic) u10))
          })
        )
      )
      
      (ok true)
    )
  )
)

;; Deposit funds to treasury
(define-public (deposit-to-treasury (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    (ok true)
  )
)

;; Update clinic verification status (owner only)
(define-public (update-clinic-verification (clinic-id uint) (verified bool))
  (let
    ((clinic-data (map-get? clinics { clinic-id: clinic-id })))
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-some clinic-data) err-clinic-not-registered)
    
    (let
      ((clinic (unwrap! clinic-data err-clinic-not-registered)))
      (map-set clinics
        { clinic-id: clinic-id }
        (merge clinic { verified: verified })
      )
      (ok true)
    )
  )
)

;; Update governance parameters (owner only)
(define-public (update-governance-params (new-threshold uint) (new-voting-period uint) (new-deposit uint))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (var-set min-proposal-threshold new-threshold)
    (var-set voting-period new-voting-period)
    (var-set proposal-deposit new-deposit)
    (ok true)
  )
)

;; Read-only Functions

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

;; Get clinic information
(define-read-only (get-clinic (clinic-id uint))
  (map-get? clinics { clinic-id: clinic-id })
)

;; Get vote information
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

;; Get milestone details
(define-read-only (get-milestone (milestone-id uint))
  (map-get? milestones { milestone-id: milestone-id })
)

;; Get user balance
(define-read-only (get-balance (user principal))
  (get-user-balance user)
)

;; Get treasury balance
(define-read-only (get-treasury-balance)
  (var-get treasury-balance)
)

;; Get current proposal ID
(define-read-only (get-current-proposal-id)
  (var-get next-proposal-id)
)

;; Get current clinic ID
(define-read-only (get-current-clinic-id)
  (var-get next-clinic-id)
)

;; Get current milestone ID
(define-read-only (get-current-milestone-id)
  (var-get next-milestone-id)
)

;; Get governance parameters
(define-read-only (get-governance-params)
  {
    min-proposal-threshold: (var-get min-proposal-threshold),
    voting-period: (var-get voting-period),
    proposal-deposit: (var-get proposal-deposit)
  }
)

;; Check if proposal is active and can be voted on
(define-read-only (is-proposal-active (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal (and 
      (is-eq (get status proposal) "active")
      (<= stacks-block-height (get end-block proposal))
    )
    false
  )
)

;; Get proposal vote counts
(define-read-only (get-proposal-votes (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal {
      votes-for: (get votes-for proposal),
      votes-against: (get votes-against proposal),
      total-votes: (+ (get votes-for proposal) (get votes-against proposal))
    }
    { votes-for: u0, votes-against: u0, total-votes: u0 }
  )
)

;; Check if user has voted on proposal
(define-read-only (has-voted (proposal-id uint) (voter principal))
  (is-some (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

;; Get clinic reputation and stats
(define-read-only (get-clinic-stats (clinic-id uint))
  (match (map-get? clinics { clinic-id: clinic-id })
    clinic {
      total-funded: (get total-funded clinic),
      reputation-score: (get reputation-score clinic),
      verified: (get verified clinic),
      active: (get active clinic)
    }
    { total-funded: u0, reputation-score: u0, verified: false, active: false }
  )
)

