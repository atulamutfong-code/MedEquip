;; Equipment Leasing Contract
;; Manages leasing agreements, payments, and DAO governance for hospital equipment sharing

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_LEASE_NOT_FOUND (err u201))
(define-constant ERR_EQUIPMENT_NOT_AVAILABLE (err u202))
(define-constant ERR_INSUFFICIENT_DEPOSIT (err u203))
(define-constant ERR_LEASE_ALREADY_ACTIVE (err u204))
(define-constant ERR_LEASE_NOT_ACTIVE (err u205))
(define-constant ERR_PAYMENT_FAILED (err u206))
(define-constant ERR_INVALID_DURATION (err u207))
(define-constant ERR_DISPUTE_ALREADY_EXISTS (err u208))
(define-constant ERR_DISPUTE_NOT_FOUND (err u209))
(define-constant ERR_INVALID_RATING (err u210))
(define-constant ERR_LEASE_OVERDUE (err u211))
(define-constant ERR_NOT_LESSEE (err u212))
(define-constant ERR_NOT_LESSOR (err u213))

;; Lease status constants
(define-constant LEASE_STATUS_PENDING "pending")
(define-constant LEASE_STATUS_ACTIVE "active")
(define-constant LEASE_STATUS_COMPLETED "completed")
(define-constant LEASE_STATUS_CANCELLED "cancelled")
(define-constant LEASE_STATUS_OVERDUE "overdue")

;; Dispute status constants
(define-constant DISPUTE_STATUS_OPEN "open")
(define-constant DISPUTE_STATUS_RESOLVED "resolved")
(define-constant DISPUTE_STATUS_ESCALATED "escalated")

;; DAO voting constants
(define-constant VOTING_PERIOD u1440) ;; 24 hours in blocks
(define-constant MIN_QUORUM u3) ;; Minimum voters needed

;; Data Variables
(define-data-var next-lease-id uint u1)
(define-data-var next-proposal-id uint u1)
(define-data-var next-dispute-id uint u1)
(define-data-var total-leases uint u0)
(define-data-var total-disputes uint u0)
(define-data-var dao-treasury uint u0)
(define-data-var base-fee-rate uint u5) ;; 5% platform fee
(define-data-var contract-paused bool false)

;; Data Maps
;; Lease agreements: lease-id -> lease data
(define-map leases uint {
    equipment-id: uint,
    lessor: principal,
    lessee: principal,
    daily-rate: uint,
    deposit-amount: uint,
    start-block: uint,
    end-block: uint,
    duration-days: uint,
    total-cost: uint,
    status: (string-ascii 20),
    created-block: uint,
    completion-block: (optional uint),
    lessor-rating: (optional uint),
    lessee-rating: (optional uint)
})

;; Lease payments tracking: lease-id -> payment info
(define-map lease-payments uint {
    deposit-paid: bool,
    rental-payments: uint,
    total-paid: uint,
    last-payment-block: uint,
    overdue-amount: uint
})

;; DAO proposals: proposal-id -> proposal data
(define-map dao-proposals uint {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 300),
    proposal-type: (string-ascii 20), ;; "fee-change", "policy", "dispute"
    target-value: uint,
    created-block: uint,
    voting-end-block: uint,
    yes-votes: uint,
    no-votes: uint,
    executed: bool,
    approved: bool
})

;; Voting records: (proposal-id, voter) -> vote info
(define-map votes {proposal-id: uint, voter: principal} {
    vote: bool,
    voting-power: uint,
    block-height: uint
})

;; Dispute management: dispute-id -> dispute data
(define-map disputes uint {
    lease-id: uint,
    complainant: principal,
    respondent: principal,
    dispute-type: (string-ascii 50),
    description: (string-ascii 500),
    evidence: (string-ascii 300),
    created-block: uint,
    resolution-block: (optional uint),
    status: (string-ascii 20),
    resolution: (string-ascii 300),
    compensation-amount: uint
})

;; DAO member information: principal -> member data
(define-map dao-members principal {
    stake: uint,
    voting-power: uint,
    join-block: uint,
    total-votes: uint,
    is-active: bool
})

;; Reputation tracking: principal -> reputation data
(define-map user-reputation principal {
    total-leases: uint,
    successful-leases: uint,
    average-rating: uint,
    total-disputes: uint,
    resolved-disputes: uint,
    reputation-score: uint
})

;; Revenue sharing: principal -> earnings
(define-map user-earnings principal uint)

;; Read-only functions
(define-read-only (get-lease-info (lease-id uint))
    (map-get? leases lease-id)
)

(define-read-only (get-lease-payment-info (lease-id uint))
    (map-get? lease-payments lease-id)
)

(define-read-only (get-proposal-info (proposal-id uint))
    (map-get? dao-proposals proposal-id)
)

(define-read-only (get-dispute-info (dispute-id uint))
    (map-get? disputes dispute-id)
)

(define-read-only (get-user-reputation (user principal))
    (default-to 
        {total-leases: u0, successful-leases: u0, average-rating: u0, total-disputes: u0, resolved-disputes: u0, reputation-score: u100}
        (map-get? user-reputation user)
    )
)

(define-read-only (get-dao-member-info (member principal))
    (map-get? dao-members member)
)

(define-read-only (get-user-earnings (user principal))
    (default-to u0 (map-get? user-earnings user))
)

(define-read-only (get-total-leases)
    (var-get total-leases)
)

(define-read-only (get-dao-treasury)
    (var-get dao-treasury)
)

(define-read-only (calculate-lease-cost (daily-rate uint) (duration-days uint))
    (let (
        (base-cost (* daily-rate duration-days))
        (platform-fee (/ (* base-cost (var-get base-fee-rate)) u100))
    )
        (+ base-cost platform-fee)
    )
)

(define-read-only (calculate-deposit-amount (daily-rate uint) (duration-days uint))
    ;; Deposit is 20% of total lease cost
    (/ (* (calculate-lease-cost daily-rate duration-days) u20) u100)
)

(define-read-only (is-lease-overdue (lease-id uint))
    (match (map-get? leases lease-id)
        lease (and 
            (is-eq (get status lease) LEASE_STATUS_ACTIVE)
            (> burn-block-height (get end-block lease))
        )
        false
    )
)

;; Public functions
;; Join DAO as a member
(define-public (join-dao (stake-amount uint))
    (let (
        (caller tx-sender)
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (> stake-amount u0) ERR_INSUFFICIENT_DEPOSIT)
        (asserts! (is-none (map-get? dao-members caller)) ERR_LEASE_ALREADY_ACTIVE)
        
        ;; Add member to DAO
        (map-set dao-members caller {
            stake: stake-amount,
            voting-power: stake-amount, ;; Voting power equals stake
            join-block: burn-block-height,
            total-votes: u0,
            is-active: true
        })
        
        ;; Initialize reputation
        (map-set user-reputation caller {
            total-leases: u0,
            successful-leases: u0,
            average-rating: u0,
            total-disputes: u0,
            resolved-disputes: u0,
            reputation-score: u100
        })
        
        (print {action: "dao-member-joined", member: caller, stake: stake-amount})
        (ok true)
    )
)

;; Create a new lease request
(define-public (create-lease 
    (equipment-id uint)
    (lessor principal)
    (duration-days uint)
    (daily-rate uint)
)
    (let (
        (caller tx-sender)
        (lease-id (var-get next-lease-id))
        (total-cost (calculate-lease-cost daily-rate duration-days))
        (deposit-amount (calculate-deposit-amount daily-rate duration-days))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (> duration-days u0) ERR_INVALID_DURATION)
        (asserts! (> daily-rate u0) ERR_INVALID_DURATION)
        (asserts! (not (is-eq caller lessor)) ERR_NOT_AUTHORIZED)
        
        ;; Create lease record
        (map-set leases lease-id {
            equipment-id: equipment-id,
            lessor: lessor,
            lessee: caller,
            daily-rate: daily-rate,
            deposit-amount: deposit-amount,
            start-block: burn-block-height,
            end-block: (+ burn-block-height (* duration-days u144)), ;; Approximate blocks per day
            duration-days: duration-days,
            total-cost: total-cost,
            status: LEASE_STATUS_PENDING,
            created-block: burn-block-height,
            completion-block: none,
            lessor-rating: none,
            lessee-rating: none
        })
        
        ;; Initialize payment tracking
        (map-set lease-payments lease-id {
            deposit-paid: false,
            rental-payments: u0,
            total-paid: u0,
            last-payment-block: u0,
            overdue-amount: u0
        })
        
        ;; Update counters
        (var-set next-lease-id (+ lease-id u1))
        (var-set total-leases (+ (var-get total-leases) u1))
        
        (print {action: "lease-created", lease-id: lease-id, equipment-id: equipment-id, lessee: caller})
        (ok lease-id)
    )
)

;; Approve lease by lessor
(define-public (approve-lease (lease-id uint))
    (let (
        (caller tx-sender)
        (lease (unwrap! (map-get? leases lease-id) ERR_LEASE_NOT_FOUND))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq caller (get lessor lease)) ERR_NOT_LESSOR)
        (asserts! (is-eq (get status lease) LEASE_STATUS_PENDING) ERR_LEASE_ALREADY_ACTIVE)
        
        ;; Update lease status to active
        (map-set leases lease-id 
            (merge lease {status: LEASE_STATUS_ACTIVE})
        )
        
        (print {action: "lease-approved", lease-id: lease-id, lessor: caller})
        (ok true)
    )
)

;; Pay lease deposit
(define-public (pay-deposit (lease-id uint))
    (let (
        (caller tx-sender)
        (lease (unwrap! (map-get? leases lease-id) ERR_LEASE_NOT_FOUND))
        (payment-info (unwrap! (map-get? lease-payments lease-id) ERR_LEASE_NOT_FOUND))
        (deposit-amount (get deposit-amount lease))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq caller (get lessee lease)) ERR_NOT_LESSEE)
        (asserts! (not (get deposit-paid payment-info)) ERR_LEASE_ALREADY_ACTIVE)
        
        ;; Update payment info
        (map-set lease-payments lease-id 
            (merge payment-info {
                deposit-paid: true,
                total-paid: (+ (get total-paid payment-info) deposit-amount),
                last-payment-block: burn-block-height
            })
        )
        
        ;; Add to DAO treasury
        (let (
            (platform-fee (/ (* deposit-amount (var-get base-fee-rate)) u100))
        )
            (var-set dao-treasury (+ (var-get dao-treasury) platform-fee))
        )
        
        (print {action: "deposit-paid", lease-id: lease-id, amount: deposit-amount})
        (ok true)
    )
)

;; Complete lease and return equipment
(define-public (complete-lease (lease-id uint) (condition-rating uint))
    (let (
        (caller tx-sender)
        (lease (unwrap! (map-get? leases lease-id) ERR_LEASE_NOT_FOUND))
        (payment-info (unwrap! (map-get? lease-payments lease-id) ERR_LEASE_NOT_FOUND))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (or (is-eq caller (get lessee lease)) (is-eq caller (get lessor lease))) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq (get status lease) LEASE_STATUS_ACTIVE) ERR_LEASE_NOT_ACTIVE)
        (asserts! (<= condition-rating u100) ERR_INVALID_RATING)
        
        ;; Update lease status
        (map-set leases lease-id 
            (merge lease {
                status: LEASE_STATUS_COMPLETED,
                completion-block: (some burn-block-height)
            })
        )
        
        ;; Update user reputation
        (update-user-reputation (get lessee lease) true condition-rating)
        (update-user-reputation (get lessor lease) true condition-rating)
        
        ;; Process final payment settlement
        (let (
            (lessor-earnings (- (get total-cost lease) (/ (* (get total-cost lease) (var-get base-fee-rate)) u100)))
        )
            (map-set user-earnings (get lessor lease) 
                (+ (get-user-earnings (get lessor lease)) lessor-earnings)
            )
        )
        
        (print {action: "lease-completed", lease-id: lease-id, condition-rating: condition-rating})
        (ok true)
    )
)

;; Create a dispute
(define-public (create-dispute 
    (lease-id uint)
    (dispute-type (string-ascii 50))
    (description (string-ascii 500))
    (evidence (string-ascii 300))
)
    (let (
        (caller tx-sender)
        (dispute-id (var-get next-dispute-id))
        (lease (unwrap! (map-get? leases lease-id) ERR_LEASE_NOT_FOUND))
        (respondent (if (is-eq caller (get lessee lease)) (get lessor lease) (get lessee lease)))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (or (is-eq caller (get lessee lease)) (is-eq caller (get lessor lease))) ERR_NOT_AUTHORIZED)
        
        ;; Create dispute record
        (map-set disputes dispute-id {
            lease-id: lease-id,
            complainant: caller,
            respondent: respondent,
            dispute-type: dispute-type,
            description: description,
            evidence: evidence,
            created-block: burn-block-height,
            resolution-block: none,
            status: DISPUTE_STATUS_OPEN,
            resolution: "",
            compensation-amount: u0
        })
        
        ;; Update counters
        (var-set next-dispute-id (+ dispute-id u1))
        (var-set total-disputes (+ (var-get total-disputes) u1))
        
        (print {action: "dispute-created", dispute-id: dispute-id, lease-id: lease-id, complainant: caller})
        (ok dispute-id)
    )
)

;; Create DAO proposal
(define-public (create-dao-proposal 
    (title (string-ascii 100))
    (description (string-ascii 300))
    (proposal-type (string-ascii 20))
    (target-value uint)
)
    (let (
        (caller tx-sender)
        (proposal-id (var-get next-proposal-id))
        (member-info (unwrap! (map-get? dao-members caller) ERR_NOT_AUTHORIZED))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (get is-active member-info) ERR_NOT_AUTHORIZED)
        
        ;; Create proposal
        (map-set dao-proposals proposal-id {
            proposer: caller,
            title: title,
            description: description,
            proposal-type: proposal-type,
            target-value: target-value,
            created-block: burn-block-height,
            voting-end-block: (+ burn-block-height VOTING_PERIOD),
            yes-votes: u0,
            no-votes: u0,
            executed: false,
            approved: false
        })
        
        (var-set next-proposal-id (+ proposal-id u1))
        
        (print {action: "proposal-created", proposal-id: proposal-id, proposer: caller})
        (ok proposal-id)
    )
)

;; Vote on DAO proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-yes bool))
    (let (
        (caller tx-sender)
        (proposal (unwrap! (map-get? dao-proposals proposal-id) ERR_LEASE_NOT_FOUND))
        (member-info (unwrap! (map-get? dao-members caller) ERR_NOT_AUTHORIZED))
        (voting-power (get voting-power member-info))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (get is-active member-info) ERR_NOT_AUTHORIZED)
        (asserts! (<= burn-block-height (get voting-end-block proposal)) ERR_LEASE_OVERDUE)
        (asserts! (is-none (map-get? votes {proposal-id: proposal-id, voter: caller})) ERR_LEASE_ALREADY_ACTIVE)
        
        ;; Record vote
        (map-set votes {proposal-id: proposal-id, voter: caller} {
            vote: vote-yes,
            voting-power: voting-power,
            block-height: burn-block-height
        })
        
        ;; Update proposal vote counts
        (map-set dao-proposals proposal-id 
            (merge proposal {
                yes-votes: (if vote-yes (+ (get yes-votes proposal) voting-power) (get yes-votes proposal)),
                no-votes: (if vote-yes (get no-votes proposal) (+ (get no-votes proposal) voting-power))
            })
        )
        
        ;; Update member vote count
        (map-set dao-members caller 
            (merge member-info {total-votes: (+ (get total-votes member-info) u1)})
        )
        
        (print {action: "vote-cast", proposal-id: proposal-id, voter: caller, vote: vote-yes})
        (ok true)
    )
)

;; Helper functions
(define-private (update-user-reputation (user principal) (successful bool) (rating uint))
    (let (
        (current-rep (get-user-reputation user))
        (new-total (+ (get total-leases current-rep) u1))
        (new-successful (if successful (+ (get successful-leases current-rep) u1) (get successful-leases current-rep)))
        (new-avg-rating (if (> new-total u0) (/ (+ (* (get average-rating current-rep) (get total-leases current-rep)) rating) new-total) u0))
        (new-score (if successful 
                      (if (> (+ (get reputation-score current-rep) u5) u100) u100 (+ (get reputation-score current-rep) u5))
                      (if (< (get reputation-score current-rep) u10) u0 (- (get reputation-score current-rep) u10))))
    )
        (map-set user-reputation user {
            total-leases: new-total,
            successful-leases: new-successful,
            average-rating: new-avg-rating,
            total-disputes: (get total-disputes current-rep),
            resolved-disputes: (get resolved-disputes current-rep),
            reputation-score: new-score
        })
    )
)

;; Admin functions
(define-public (pause-contract)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (var-set contract-paused true)
        (ok true)
    )
)

(define-public (unpause-contract)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (var-set contract-paused false)
        (ok true)
    )
)

;; Contract initialization
(begin
    (print "Equipment Leasing Contract deployed successfully")
)

;; title: equipment-leasing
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

