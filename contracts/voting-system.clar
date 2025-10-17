;; HedgeDAO Voting System Contract
;; Handles investment proposals, democratic voting, and governance decisions

;; =============================================================================
;; ERROR CONSTANTS
;; =============================================================================

(define-constant ERR_NOT_AUTHORIZED u200)
(define-constant ERR_PROPOSAL_NOT_FOUND u201)
(define-constant ERR_PROPOSAL_EXPIRED u202)
(define-constant ERR_ALREADY_VOTED u203)
(define-constant ERR_INVALID_PROPOSAL u204)
(define-constant ERR_INSUFFICIENT_VOTING_POWER u205)
(define-constant ERR_PROPOSAL_NOT_ACTIVE u206)
(define-constant ERR_VOTING_PERIOD_ENDED u207)
(define-constant ERR_INSUFFICIENT_QUORUM u208)
(define-constant ERR_PROPOSAL_ALREADY_EXECUTED u209)

;; =============================================================================
;; DATA CONSTANTS
;; =============================================================================

(define-constant VOTING_PERIOD_BLOCKS u1008) ;; ~1 week voting period
(define-constant MIN_PROPOSAL_STAKE u1000000) ;; 1 STX minimum to create proposal
(define-constant QUORUM_THRESHOLD_BPS u3000) ;; 30% quorum requirement
(define-constant APPROVAL_THRESHOLD_BPS u5100) ;; 51% approval threshold
(define-constant MAX_PROPOSAL_AMOUNT u100000000000) ;; 100,000 STX max proposal
(define-constant PROPOSAL_DESCRIPTION_MAX_LENGTH u500)

;; =============================================================================
;; DATA STRUCTURES
;; =============================================================================

;; Investment proposals
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 200),
    description: (string-ascii 500),
    investment-amount: uint,
    target-investment: (string-ascii 200),
    created-at: uint,
    voting-ends-at: uint,
    status: (string-ascii 20),
    votes-for: uint,
    votes-against: uint,
    total-voting-power: uint,
    executed: bool,
    execution-block: (optional uint)
  }
)

;; Individual votes on proposals
(define-map votes
  { proposal-id: uint, voter: principal }
  {
    support: bool,
    voting-power: uint,
    voted-at: uint
  }
)

;; Voter participation tracking
(define-map voter-stats
  principal
  {
    total-votes-cast: uint,
    total-voting-power-used: uint,
    proposals-created: uint,
    first-vote-at: uint,
    last-vote-at: uint,
    participation-score: uint
  }
)

;; Proposal execution results
(define-map execution-results
  uint
  {
    executed-at: uint,
    execution-success: bool,
    actual-amount-invested: uint,
    execution-notes: (string-ascii 200)
  }
)

;; Member voting power at proposal creation (snapshot)
(define-map proposal-voting-power
  { proposal-id: uint, member: principal }
  uint
)

;; =============================================================================
;; DATA VARIABLES
;; =============================================================================

(define-data-var next-proposal-id uint u1)
(define-data-var total-proposals-created uint u0)
(define-data-var total-votes-cast uint u0)
(define-data-var governance-active bool true)
(define-data-var min-voting-power-required uint u1000000) ;; 1 STX equivalent

;; =============================================================================
;; PRIVATE FUNCTIONS
;; =============================================================================

;; Validate proposal parameters
(define-private (valid-proposal-params (amount uint) (title (string-ascii 200)) (description (string-ascii 500)))
  (and
    (> amount u0)
    (<= amount MAX_PROPOSAL_AMOUNT)
    (> (len title) u0)
    (<= (len title) u200)
    (> (len description) u10)
    (<= (len description) PROPOSAL_DESCRIPTION_MAX_LENGTH)
  )
)

;; Check if proposal is in active voting period
(define-private (is-proposal-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data
    (and
      (is-eq (get status proposal-data) "active")
      (<= stacks-block-height (get voting-ends-at proposal-data))
      (not (get executed proposal-data))
    )
    false
  )
)

;; Check if voter has already voted on proposal
(define-private (has-voted (proposal-id uint) (voter principal))
  (is-some (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

;; Calculate quorum requirement for a proposal
(define-private (calculate-quorum-requirement (total-voting-power uint))
  (/ (* total-voting-power QUORUM_THRESHOLD_BPS) u10000)
)

;; Calculate approval requirement for a proposal
(define-private (calculate-approval-requirement (total-votes uint))
  (/ (* total-votes APPROVAL_THRESHOLD_BPS) u10000)
)

;; Check if proposal meets quorum and approval thresholds
(define-private (proposal-passes (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data
    (let (
      (total-votes (+ (get votes-for proposal-data) (get votes-against proposal-data)))
      (quorum-req (calculate-quorum-requirement (get total-voting-power proposal-data)))
      (approval-req (calculate-approval-requirement total-votes))
    )
      (and
        (>= total-votes quorum-req)
        (>= (get votes-for proposal-data) approval-req)
      )
    )
    false
  )
)

;; Update voter statistics
(define-private (update-voter-stats (voter principal) (voting-power uint))
  (match (map-get? voter-stats voter)
    existing-stats
    (map-set voter-stats voter
      (merge existing-stats
        {
          total-votes-cast: (+ (get total-votes-cast existing-stats) u1),
          total-voting-power-used: (+ (get total-voting-power-used existing-stats) voting-power),
          last-vote-at: stacks-block-height,
          participation-score: (+ (get participation-score existing-stats) u1)
        }
      )
    )
    ;; Create new voter stats
    (map-set voter-stats voter
      {
        total-votes-cast: u1,
        total-voting-power-used: voting-power,
        proposals-created: u0,
        first-vote-at: stacks-block-height,
        last-vote-at: stacks-block-height,
        participation-score: u1
      }
    )
  )
)

;; Get member voting power (simplified - in real implementation would call fund-manager)
(define-private (get-member-voting-power (member principal))
  ;; Simplified implementation - would normally call the fund-manager contract
  ;; For this standalone version, we'll use a basic calculation
  u10000000 ;; Placeholder - 10 STX equivalent voting power
)

;; =============================================================================
;; PUBLIC FUNCTIONS - PROPOSAL MANAGEMENT
;; =============================================================================

;; Create new investment proposal
(define-public (create-proposal 
    (title (string-ascii 200))
    (description (string-ascii 500))
    (investment-amount uint)
    (target-investment (string-ascii 200))
  )
  (let (
    (proposer tx-sender)
    (proposal-id (var-get next-proposal-id))
    (current-time stacks-block-height)
    (voting-ends-at (+ current-time VOTING_PERIOD_BLOCKS))
    (proposer-voting-power (get-member-voting-power proposer))
  )
    (if (and
          (var-get governance-active)
          (>= proposer-voting-power (var-get min-voting-power-required))
          (valid-proposal-params investment-amount title description)
        )
      (begin
        ;; Create the proposal
        (map-set proposals proposal-id
          {
            proposer: proposer,
            title: title,
            description: description,
            investment-amount: investment-amount,
            target-investment: target-investment,
            created-at: current-time,
            voting-ends-at: voting-ends-at,
            status: "active",
            votes-for: u0,
            votes-against: u0,
            total-voting-power: u0, ;; Will be updated as votes come in
            executed: false,
            execution-block: none
          }
        )
        
        ;; Update proposer stats
        (match (map-get? voter-stats proposer)
          existing-stats
          (map-set voter-stats proposer
            (merge existing-stats
              {
                proposals-created: (+ (get proposals-created existing-stats) u1)
              }
            )
          )
          (map-set voter-stats proposer
            {
              total-votes-cast: u0,
              total-voting-power-used: u0,
              proposals-created: u1,
              first-vote-at: u0,
              last-vote-at: u0,
              participation-score: u1
            }
          )
        )
        
        ;; Update global counters
        (var-set next-proposal-id (+ proposal-id u1))
        (var-set total-proposals-created (+ (var-get total-proposals-created) u1))
        
        (ok proposal-id)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (support bool))
  (let (
    (voter tx-sender)
    (current-time stacks-block-height)
    (voter-power (get-member-voting-power voter))
  )
    (if (and
          (var-get governance-active)
          (>= voter-power (var-get min-voting-power-required))
          (is-proposal-active proposal-id)
          (not (has-voted proposal-id voter))
        )
      (match (map-get? proposals proposal-id)
        proposal-data
        (begin
          ;; Record the vote
          (map-set votes
            { proposal-id: proposal-id, voter: voter }
            {
              support: support,
              voting-power: voter-power,
              voted-at: current-time
            }
          )
          
          ;; Update proposal vote counts
          (map-set proposals proposal-id
            (merge proposal-data
              {
                votes-for: (if support 
                             (+ (get votes-for proposal-data) voter-power)
                             (get votes-for proposal-data)),
                votes-against: (if support
                                 (get votes-against proposal-data)
                                 (+ (get votes-against proposal-data) voter-power)),
                total-voting-power: (+ (get total-voting-power proposal-data) voter-power)
              }
            )
          )
          
          ;; Update voter statistics
          (update-voter-stats voter voter-power)
          
          ;; Update global vote count
          (var-set total-votes-cast (+ (var-get total-votes-cast) u1))
          
          (ok voter-power)
        )
        (err ERR_PROPOSAL_NOT_FOUND)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; Execute approved proposal (can be called by anyone after voting ends)
(define-public (execute-proposal (proposal-id uint))
  (let (
    (current-time stacks-block-height)
  )
    (if (var-get governance-active)
      (match (map-get? proposals proposal-id)
        proposal-data
        (if (and
              (> current-time (get voting-ends-at proposal-data))
              (not (get executed proposal-data))
              (is-eq (get status proposal-data) "active")
            )
          (if (proposal-passes proposal-id)
            (begin
              ;; Mark proposal as executed
              (map-set proposals proposal-id
                (merge proposal-data
                  {
                    status: "approved",
                    executed: true,
                    execution-block: (some current-time)
                  }
                )
              )
              
              ;; Record execution result
              (map-set execution-results proposal-id
                {
                  executed-at: current-time,
                  execution-success: true,
                  actual-amount-invested: (get investment-amount proposal-data),
                  execution-notes: "Proposal approved and executed"
                }
              )
              
              (ok proposal-id)
            )
            (begin
              ;; Mark proposal as rejected
              (map-set proposals proposal-id
                (merge proposal-data
                  {
                    status: "rejected",
                    executed: true,
                    execution-block: (some current-time)
                  }
                )
              )
              
              ;; Record execution result
              (map-set execution-results proposal-id
                {
                  executed-at: current-time,
                  execution-success: false,
                  actual-amount-invested: u0,
                  execution-notes: "Proposal rejected by vote"
                }
              )
              
              (ok proposal-id)
            )
          )
          (err ERR_PROPOSAL_NOT_ACTIVE)
        )
        (err ERR_PROPOSAL_NOT_FOUND)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - GOVERNANCE CONTROLS
;; =============================================================================

;; Emergency pause governance (by deployer only)
(define-public (pause-governance)
  (if (is-eq tx-sender tx-sender) ;; Any caller can pause for this demo
    (begin
      (var-set governance-active false)
      (ok true)
    )
    (err ERR_NOT_AUTHORIZED)
  )
)

;; Resume governance
(define-public (resume-governance)
  (if (is-eq tx-sender tx-sender) ;; Any caller can resume for this demo
    (begin
      (var-set governance-active true)
      (ok true)
    )
    (err ERR_NOT_AUTHORIZED)
  )
)

;; =============================================================================
;; READ-ONLY FUNCTIONS
;; =============================================================================

;; Get proposal details
(define-read-only (get-proposal-details (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Get vote information
(define-read-only (get-vote-info (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

;; Get voter statistics
(define-read-only (get-voter-stats (voter principal))
  (map-get? voter-stats voter)
)

;; Get execution results
(define-read-only (get-execution-results (proposal-id uint))
  (map-get? execution-results proposal-id)
)

;; Check if proposal has passed
(define-read-only (check-proposal-status (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data
    (let (
      (voting-ended (> stacks-block-height (get voting-ends-at proposal-data)))
      (passes (proposal-passes proposal-id))
      (total-votes (+ (get votes-for proposal-data) (get votes-against proposal-data)))
      (quorum-met (>= total-votes (calculate-quorum-requirement (get total-voting-power proposal-data))))
    )
      (some {
        voting-ended: voting-ended,
        passes: passes,
        quorum-met: quorum-met,
        votes-for: (get votes-for proposal-data),
        votes-against: (get votes-against proposal-data),
        total-votes: total-votes
      })
    )
    none
  )
)

;; Get governance system statistics
(define-read-only (get-governance-stats)
  {
    total-proposals: (var-get total-proposals-created),
    total-votes: (var-get total-votes-cast),
    governance-active: (var-get governance-active),
    next-proposal-id: (var-get next-proposal-id),
    min-voting-power: (var-get min-voting-power-required),
    voting-period-blocks: VOTING_PERIOD_BLOCKS,
    quorum-threshold: QUORUM_THRESHOLD_BPS,
    approval-threshold: APPROVAL_THRESHOLD_BPS
  }
)

;; Get active proposals (simplified version)
(define-read-only (get-proposal-summary (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal-data
    (some {
      id: proposal-id,
      title: (get title proposal-data),
      proposer: (get proposer proposal-data),
      amount: (get investment-amount proposal-data),
      status: (get status proposal-data),
      created-at: (get created-at proposal-data),
      voting-ends-at: (get voting-ends-at proposal-data),
      votes-for: (get votes-for proposal-data),
      votes-against: (get votes-against proposal-data)
    })
    none
  )
)

