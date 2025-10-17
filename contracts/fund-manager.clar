;; HedgeDAO Fund Manager Contract
;; Manages fund operations, member management, and investment tracking

;; =============================================================================
;; ERROR CONSTANTS
;; =============================================================================

(define-constant ERR_NOT_AUTHORIZED u100)
(define-constant ERR_INSUFFICIENT_STAKE u101)
(define-constant ERR_MEMBER_NOT_FOUND u102)
(define-constant ERR_MEMBER_ALREADY_EXISTS u103)
(define-constant ERR_INSUFFICIENT_FUND_BALANCE u104)
(define-constant ERR_WITHDRAWAL_TOO_LARGE u105)
(define-constant ERR_INVALID_AMOUNT u106)
(define-constant ERR_FUND_LOCKED u107)
(define-constant ERR_MINIMUM_STAKE_NOT_MET u108)
(define-constant ERR_TRANSFER_FAILED u109)

;; =============================================================================
;; DATA CONSTANTS
;; =============================================================================

(define-constant FUND_MANAGER tx-sender)
(define-constant MIN_STAKE u10000000) ;; 10 STX minimum stake
(define-constant MANAGEMENT_FEE_BPS u200) ;; 2% annual management fee
(define-constant PERFORMANCE_FEE_BPS u2000) ;; 20% performance fee
(define-constant WITHDRAWAL_LOCK_PERIOD u2016) ;; ~2 weeks in blocks
(define-constant MAX_MEMBER_ALLOCATION_BPS u2000) ;; 20% max allocation per investment

;; =============================================================================
;; DATA STRUCTURES
;; =============================================================================

;; Member information and stake tracking
(define-map members
  principal
  {
    stake: uint,
    joined-at: uint,
    total-profits-claimed: uint,
    voting-power: uint,
    active: bool,
    last-activity: uint,
    withdrawal-requests: uint
  }
)

;; Investment tracking
(define-map investments
  uint
  {
    amount: uint,
    target: (string-ascii 200),
    created-at: uint,
    status: (string-ascii 20),
    returns: uint,
    performance: uint
  }
)

;; Fund performance tracking
(define-map fund-performance
  uint ;; period (quarterly)
  {
    total-assets: uint,
    total-returns: uint,
    member-count: uint,
    performance-fee-collected: uint,
    management-fee-collected: uint,
    timestamp: uint
  }
)

;; Member profit tracking
(define-map member-profits
  { member: principal, period: uint }
  {
    base-distribution: uint,
    performance-bonus: uint,
    claimed: bool,
    calculated-at: uint
  }
)

;; Withdrawal requests
(define-map withdrawal-requests
  uint
  {
    member: principal,
    amount: uint,
    requested-at: uint,
    processed: bool
  }
)

;; =============================================================================
;; DATA VARIABLES
;; =============================================================================

(define-data-var total-fund-balance uint u0)
(define-data-var total-members uint u0)
(define-data-var next-investment-id uint u1)
(define-data-var next-withdrawal-id uint u1)
(define-data-var fund-active bool true)
(define-data-var current-period uint u1)
(define-data-var last-fee-collection uint u0)
(define-data-var emergency-lock bool false)

;; =============================================================================
;; PRIVATE FUNCTIONS
;; =============================================================================

;; Calculate voting power based on stake
(define-private (calculate-voting-power (stake uint))
  stake ;; 1:1 ratio for simplicity
)

;; Calculate management fee for a period
(define-private (calculate-management-fee (assets uint) (blocks uint))
  (let (
    (annual-fee (/ (* assets MANAGEMENT_FEE_BPS) u10000))
    (period-fee (/ (* annual-fee blocks) u52560)) ;; Approximate blocks per year
  )
    period-fee
  )
)

;; Calculate member's share of total fund
(define-private (calculate-member-share (member-stake uint) (total-stakes uint))
  (if (> total-stakes u0)
    (/ (* member-stake u10000) total-stakes) ;; Return in basis points
    u0
  )
)


;; =============================================================================
;; PUBLIC FUNCTIONS - MEMBER MANAGEMENT
;; =============================================================================

;; Join the fund with initial stake
(define-public (join-fund (stake-amount uint))
  (let (
    (member tx-sender)
    (current-time stacks-block-height)
  )
    (if (and
          (>= stake-amount MIN_STAKE)
          (is-none (map-get? members member))
          (>= (stx-get-balance member) stake-amount)
        )
      (match (stx-transfer? stake-amount member (as-contract tx-sender))
        success
        (begin
          ;; Add member to the fund
          (map-set members member
            {
              stake: stake-amount,
              joined-at: current-time,
              total-profits-claimed: u0,
              voting-power: stake-amount,
              active: true,
              last-activity: current-time,
              withdrawal-requests: u0
            }
          )
          
          ;; Update fund totals
          (var-set total-fund-balance (+ (var-get total-fund-balance) stake-amount))
          (var-set total-members (+ (var-get total-members) u1))
          
          (ok member)
        )
        error (err ERR_TRANSFER_FAILED)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; Increase member stake
(define-public (increase-stake (amount uint))
  (let (
    (member tx-sender)
    (current-time stacks-block-height)
  )
    (if (and
          (is-some (map-get? members member))
          (> amount u0)
          (>= (stx-get-balance member) amount)
        )
      (match (stx-transfer? amount member (as-contract tx-sender))
        success
        (match (map-get? members member)
          member-data
          (let (
            (new-stake (+ (get stake member-data) amount))
          )
            (if (get active member-data)
              (begin
                (map-set members member
                  (merge member-data
                    {
                      stake: new-stake,
                      voting-power: new-stake,
                      last-activity: current-time
                    }
                  )
                )
                
                ;; Update fund balance
                (var-set total-fund-balance (+ (var-get total-fund-balance) amount))
                
                (ok new-stake)
              )
              (err ERR_MEMBER_NOT_FOUND)
            )
          )
          (err ERR_MEMBER_NOT_FOUND)
        )
        error (err ERR_TRANSFER_FAILED)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; Request withdrawal (with lock period)
(define-public (request-withdrawal (amount uint))
  (let (
    (member tx-sender)
    (withdrawal-id (var-get next-withdrawal-id))
    (current-time stacks-block-height)
  )
    (match (map-get? members member)
      member-data
      (if (and
            (get active member-data)
            (> amount u0)
            (<= amount (get stake member-data))
          )
        (begin
          ;; Create withdrawal request
          (map-set withdrawal-requests withdrawal-id
            {
              member: member,
              amount: amount,
              requested-at: current-time,
              processed: false
            }
          )
          
          ;; Update member withdrawal count
          (map-set members member
            (merge member-data
              {
                withdrawal-requests: (+ (get withdrawal-requests member-data) u1),
                last-activity: current-time
              }
            )
          )
          
          (var-set next-withdrawal-id (+ withdrawal-id u1))
          (ok withdrawal-id)
        )
        (err ERR_NOT_AUTHORIZED)
      )
      (err ERR_MEMBER_NOT_FOUND)
    )
  )
)

;; Process withdrawal (after lock period)
(define-public (process-withdrawal (withdrawal-id uint))
  (let (
    (current-time stacks-block-height)
  )
    (match (map-get? withdrawal-requests withdrawal-id)
      withdrawal-data
      (if (and
            (not (get processed withdrawal-data))
            (>= current-time (+ (get requested-at withdrawal-data) WITHDRAWAL_LOCK_PERIOD))
            (>= (var-get total-fund-balance) (get amount withdrawal-data))
          )
        (match (map-get? members (get member withdrawal-data))
          member-data
          (match (as-contract (stx-transfer? (get amount withdrawal-data) tx-sender (get member withdrawal-data)))
            success
            (begin
              ;; Update member stake
              (let (
                (new-stake (- (get stake member-data) (get amount withdrawal-data)))
              )
                (if (>= new-stake MIN_STAKE)
                  (map-set members (get member withdrawal-data)
                    (merge member-data
                      {
                        stake: new-stake,
                        voting-power: (calculate-voting-power new-stake),
                        last-activity: current-time
                      }
                    )
                  )
                  ;; Deactivate member if below minimum stake
                  (begin
                    (map-set members (get member withdrawal-data)
                      (merge member-data
                        {
                          stake: u0,
                          voting-power: u0,
                          active: false,
                          last-activity: current-time
                        }
                      )
                    )
                    (var-set total-members (- (var-get total-members) u1))
                  )
                )
              )
              
              ;; Mark withdrawal as processed
              (map-set withdrawal-requests withdrawal-id
                (merge withdrawal-data
                  {
                    processed: true
                  }
                )
              )
              
              ;; Update fund balance
              (var-set total-fund-balance (- (var-get total-fund-balance) (get amount withdrawal-data)))
              
              (ok withdrawal-id)
            )
            error (err ERR_TRANSFER_FAILED)
          )
          (err ERR_MEMBER_NOT_FOUND)
        )
        (err ERR_NOT_AUTHORIZED)
      )
      (err ERR_INVALID_AMOUNT)
    )
  )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - FUND OPERATIONS
;; =============================================================================

;; Record investment (by fund manager)
(define-public (record-investment (amount uint) (target (string-ascii 200)))
  (let (
    (investment-id (var-get next-investment-id))
    (current-time stacks-block-height)
  )
    (if (and
          (is-eq tx-sender FUND_MANAGER)
          (> amount u0)
          (>= (var-get total-fund-balance) amount)
        )
      (begin
        ;; Record the investment
        (map-set investments investment-id
          {
            amount: amount,
            target: target,
            created-at: current-time,
            status: "active",
            returns: u0,
            performance: u0
          }
        )
        
        ;; Update fund balance (funds are now invested)
        (var-set total-fund-balance (- (var-get total-fund-balance) amount))
        (var-set next-investment-id (+ investment-id u1))
        
        (ok investment-id)
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; Record investment returns
(define-public (record-returns (investment-id uint) (return-amount uint))
  (if (is-eq tx-sender FUND_MANAGER)
    (match (map-get? investments investment-id)
      investment-data
      (begin
        ;; Update investment with returns
        (let (
          (performance (if (> (get amount investment-data) u0)
                        (if (>= return-amount (get amount investment-data))
                          (/ (* (- return-amount (get amount investment-data)) u10000) (get amount investment-data))
                          u0)
                        u0))
        )
          (map-set investments investment-id
            (merge investment-data
              {
                returns: return-amount,
                performance: performance,
                status: "completed"
              }
            )
          )
        )
        
        ;; Add returns to fund balance
        (var-set total-fund-balance (+ (var-get total-fund-balance) return-amount))
        
        (ok return-amount)
      )
      (err ERR_INVALID_AMOUNT)
    )
    (err ERR_NOT_AUTHORIZED)
  )
)

;; Distribute profits to members (quarterly)
(define-public (distribute-profits)
  (let (
    (current-time stacks-block-height)
    (current-fund-balance (var-get total-fund-balance))
  )
    (if (is-eq tx-sender FUND_MANAGER)
      (begin
        ;; Calculate and collect management fee
        (let (
          (blocks-since-last-fee (- current-time (var-get last-fee-collection)))
          (management-fee (calculate-management-fee current-fund-balance blocks-since-last-fee))
        )
          ;; Update fee collection timestamp
          (var-set last-fee-collection current-time)
          
          ;; Record fund performance for this period
          (map-set fund-performance (var-get current-period)
            {
              total-assets: current-fund-balance,
              total-returns: current-fund-balance, ;; Simplified
              member-count: (var-get total-members),
              performance-fee-collected: u0, ;; Simplified for this implementation
              management-fee-collected: management-fee,
              timestamp: current-time
            }
          )
          
          ;; Move to next period
          (var-set current-period (+ (var-get current-period) u1))
          
          (ok current-fund-balance)
        )
      )
      (err ERR_NOT_AUTHORIZED)
    )
  )
)

;; =============================================================================
;; PUBLIC FUNCTIONS - EMERGENCY CONTROLS
;; =============================================================================

;; Toggle fund active status (by fund manager)
(define-public (toggle-fund-status)
  (if (is-eq tx-sender FUND_MANAGER)
    (begin
      (var-set fund-active (not (var-get fund-active)))
      (ok (var-get fund-active))
    )
    (err ERR_NOT_AUTHORIZED)
  )
)

;; =============================================================================
;; READ-ONLY FUNCTIONS
;; =============================================================================

;; Get member information
(define-read-only (get-member-info (member principal))
  (map-get? members member)
)

;; Get investment details
(define-read-only (get-investment-info (investment-id uint))
  (map-get? investments investment-id)
)

;; Get withdrawal request details
(define-read-only (get-withdrawal-request (withdrawal-id uint))
  (map-get? withdrawal-requests withdrawal-id)
)

;; Get fund statistics
(define-read-only (get-fund-stats)
  {
    total-balance: (var-get total-fund-balance),
    total-members: (var-get total-members),
    fund-active: (var-get fund-active),
    emergency-lock: (var-get emergency-lock),
    current-period: (var-get current-period),
    next-investment-id: (var-get next-investment-id)
  }
)

;; Get fund performance for a period
(define-read-only (get-period-performance (period uint))
  (map-get? fund-performance period)
)

;; Calculate member's current share
(define-read-only (get-member-share (member principal))
  (match (map-get? members member)
    member-data
    (let (
      (member-stake (get stake member-data))
      (total-balance (var-get total-fund-balance))
    )
      (if (> total-balance u0)
        (some (/ (* member-stake u10000) total-balance))
        (some u0)
      )
    )
    none
  )
)

