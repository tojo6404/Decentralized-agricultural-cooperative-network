;; Cooperative Member Manager Smart Contract
;; Manages farmer memberships, coordinates bulk sales, distributes proceeds, tracks reputation, and manages governance

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-insufficient-balance (err u105))
(define-constant err-not-member (err u106))
(define-constant err-invalid-status (err u107))
(define-constant err-proposal-closed (err u108))
(define-constant err-already-voted (err u109))

;; Member Status
(define-constant status-pending u1)
(define-constant status-active u2)
(define-constant status-suspended u3)
(define-constant status-inactive u4)

;; Proposal Status  
(define-constant proposal-active u1)
(define-constant proposal-passed u2)
(define-constant proposal-rejected u3)
(define-constant proposal-executed u4)

;; Cooperative fee in basis points (500 = 5%)
(define-constant cooperative-fee-bps u500)
(define-constant bps-denominator u10000)

;; Data Variables
(define-data-var total-members uint u0)
(define-data-var total-sales uint u0)
(define-data-var total-proposals uint u0)
(define-data-var cooperative-treasury uint u0)

;; Data Maps

;; Member information
(define-map members
    { member: principal }
    {
        name: (string-utf8 100),
        total-contribution: uint,
        total-earnings: uint,
        reputation-score: uint,
        status: uint,
        joined-at: uint,
        sales-count: uint
    }
)

;; Sales records
(define-map sales
    { sale-id: uint }
    {
        total-amount: uint,
        total-quantity: uint,
        buyer: principal,
        sale-date: uint,
        distributed: bool,
        created-by: principal
    }
)

;; Member contributions to specific sales
(define-map sale-contributions
    { sale-id: uint, member: principal }
    {
        quantity: uint,
        quality-score: uint,
        amount-received: uint,
        claimed: bool
    }
)

;; Governance proposals
(define-map proposals
    { proposal-id: uint }
    {
        proposer: principal,
        title: (string-utf8 100),
        description: (string-utf8 500),
        votes-for: uint,
        votes-against: uint,
        status: uint,
        created-at: uint,
        voting-ends: uint
    }
)

;; Voting records
(define-map votes
    { proposal-id: uint, voter: principal }
    {
        vote: bool,
        weight: uint,
        voted-at: uint
    }
)

;; Member reputation history
(define-map reputation-events
    { member: principal, event-id: uint }
    {
        change: int,
        reason: (string-ascii 50),
        recorded-at: uint
    }
)

;; Counters
(define-map member-reputation-count
    { member: principal }
    { count: uint }
)

(define-map sale-contributor-count
    { sale-id: uint }
    { count: uint }
)

;; Read-only functions

(define-read-only (get-member (member principal))
    (map-get? members { member: member })
)

(define-read-only (get-sale (sale-id uint))
    (map-get? sales { sale-id: sale-id })
)

(define-read-only (get-contribution (sale-id uint) (member principal))
    (map-get? sale-contributions { sale-id: sale-id, member: member })
)

(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals { proposal-id: proposal-id })
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
    (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-total-members)
    (var-get total-members)
)

(define-read-only (get-cooperative-treasury)
    (var-get cooperative-treasury)
)

(define-read-only (is-member (member principal))
    (match (get-member member)
        member-data (is-eq (get status member-data) status-active)
        false
    )
)

(define-read-only (calculate-member-share (sale-id uint) (member principal))
    (let (
        (sale (unwrap! (get-sale sale-id) err-not-found))
        (contribution (unwrap! (get-contribution sale-id member) err-not-found))
        (total-quantity (get total-quantity sale))
        (total-amount (get total-amount sale))
        (member-quantity (get quantity contribution))
        (cooperative-fee (/ (* total-amount cooperative-fee-bps) bps-denominator))
        (distributable-amount (- total-amount cooperative-fee))
    )
        (if (> total-quantity u0)
            (ok (/ (* distributable-amount member-quantity) total-quantity))
            (ok u0)
        )
    )
)

;; Public functions

(define-public (register-member (name (string-utf8 100)))
    (let (
        (member tx-sender)
    )
        (asserts! (is-none (get-member member)) err-already-exists)
        (map-set members
            { member: member }
            {
                name: name,
                total-contribution: u0,
                total-earnings: u0,
                reputation-score: u100,
                status: status-active,
                joined-at: stacks-block-height,
                sales-count: u0
            }
        )
        (map-set member-reputation-count { member: member } { count: u0 })
        (var-set total-members (+ (var-get total-members) u1))
        (ok true)
    )
)

(define-public (create-sale (total-amount uint) (total-quantity uint) (buyer principal))
    (let (
        (sale-id (+ (var-get total-sales) u1))
        (member-data (unwrap! (get-member tx-sender) err-not-member))
    )
        (asserts! (is-eq (get status member-data) status-active) err-invalid-status)
        (asserts! (> total-amount u0) err-invalid-amount)
        (asserts! (> total-quantity u0) err-invalid-amount)
        
        (map-set sales
            { sale-id: sale-id }
            {
                total-amount: total-amount,
                total-quantity: total-quantity,
                buyer: buyer,
                sale-date: stacks-block-height,
                distributed: false,
                created-by: tx-sender
            }
        )
        (map-set sale-contributor-count { sale-id: sale-id } { count: u0 })
        (var-set total-sales sale-id)
        (ok sale-id)
    )
)

(define-public (add-contribution (sale-id uint) (quantity uint) (quality-score uint))
    (let (
        (member-data (unwrap! (get-member tx-sender) err-not-member))
        (sale (unwrap! (get-sale sale-id) err-not-found))
        (contributor-count-data (unwrap! (map-get? sale-contributor-count { sale-id: sale-id }) err-not-found))
    )
        (asserts! (is-eq (get status member-data) status-active) err-invalid-status)
        (asserts! (not (get distributed sale)) err-invalid-status)
        (asserts! (> quantity u0) err-invalid-amount)
        (asserts! (<= quality-score u100) err-invalid-amount)
        (asserts! (is-none (get-contribution sale-id tx-sender)) err-already-exists)
        
        (map-set sale-contributions
            { sale-id: sale-id, member: tx-sender }
            {
                quantity: quantity,
                quality-score: quality-score,
                amount-received: u0,
                claimed: false
            }
        )
        
        (map-set members
            { member: tx-sender }
            (merge member-data {
                total-contribution: (+ (get total-contribution member-data) quantity),
                sales-count: (+ (get sales-count member-data) u1)
            })
        )
        
        (map-set sale-contributor-count
            { sale-id: sale-id }
            { count: (+ (get count contributor-count-data) u1) }
        )
        
        (ok true)
    )
)

(define-public (distribute-sale-proceeds (sale-id uint) (member principal))
    (let (
        (sale (unwrap! (get-sale sale-id) err-not-found))
        (member-data (unwrap! (get-member member) err-not-member))
        (contribution (unwrap! (get-contribution sale-id member) err-not-found))
        (member-share (unwrap! (calculate-member-share sale-id member) err-not-found))
    )
        (asserts! (not (get claimed contribution)) err-already-exists)
        (asserts! (> member-share u0) err-invalid-amount)
        
        (try! (stx-transfer? member-share (get buyer sale) member))
        
        (map-set sale-contributions
            { sale-id: sale-id, member: member }
            (merge contribution {
                amount-received: member-share,
                claimed: true
            })
        )
        
        (map-set members
            { member: member }
            (merge member-data {
                total-earnings: (+ (get total-earnings member-data) member-share)
            })
        )
        
        (let (
            (cooperative-fee (/ (* (get total-amount sale) cooperative-fee-bps) bps-denominator))
        )
            (var-set cooperative-treasury (+ (var-get cooperative-treasury) cooperative-fee))
        )
        
        (ok member-share)
    )
)

(define-public (create-proposal (title (string-utf8 100)) (description (string-utf8 500)) (voting-period uint))
    (let (
        (proposal-id (+ (var-get total-proposals) u1))
        (member-data (unwrap! (get-member tx-sender) err-not-member))
    )
        (asserts! (is-eq (get status member-data) status-active) err-invalid-status)
        (asserts! (> voting-period u0) err-invalid-amount)
        
        (map-set proposals
            { proposal-id: proposal-id }
            {
                proposer: tx-sender,
                title: title,
                description: description,
                votes-for: u0,
                votes-against: u0,
                status: proposal-active,
                created-at: stacks-block-height,
                voting-ends: (+ stacks-block-height voting-period)
            }
        )
        (var-set total-proposals proposal-id)
        (ok proposal-id)
    )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
    (let (
        (proposal (unwrap! (get-proposal proposal-id) err-not-found))
        (member-data (unwrap! (get-member tx-sender) err-not-member))
        (vote-weight (get total-contribution member-data))
    )
        (asserts! (is-eq (get status member-data) status-active) err-invalid-status)
        (asserts! (is-eq (get status proposal) proposal-active) err-proposal-closed)
        (asserts! (<= stacks-block-height (get voting-ends proposal)) err-proposal-closed)
        (asserts! (is-none (get-vote proposal-id tx-sender)) err-already-voted)
        
        (map-set votes
            { proposal-id: proposal-id, voter: tx-sender }
            {
                vote: vote-for,
                weight: vote-weight,
                voted-at: stacks-block-height
            }
        )
        
        (map-set proposals
            { proposal-id: proposal-id }
            (merge proposal {
                votes-for: (if vote-for (+ (get votes-for proposal) vote-weight) (get votes-for proposal)),
                votes-against: (if vote-for (get votes-against proposal) (+ (get votes-against proposal) vote-weight))
            })
        )
        
        (ok true)
    )
)

(define-public (update-member-reputation (member principal) (change int) (reason (string-ascii 50)))
    (let (
        (member-data (unwrap! (get-member member) err-not-member))
        (reputation-count-data (unwrap! (map-get? member-reputation-count { member: member }) err-not-found))
        (event-id (+ (get count reputation-count-data) u1))
        (current-reputation (to-int (get reputation-score member-data)))
        (new-reputation (+ current-reputation change))
    )
        (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get created-by (unwrap! (get-sale u1) err-not-found)))) err-unauthorized)
        
        (map-set reputation-events
            { member: member, event-id: event-id }
            {
                change: change,
                reason: reason,
                recorded-at: stacks-block-height
            }
        )
        
        (map-set member-reputation-count
            { member: member }
            { count: event-id }
        )
        
        (map-set members
            { member: member }
            (merge member-data {
                reputation-score: (if (< new-reputation 0) u0 (to-uint new-reputation))
            })
        )
        
        (ok true)
    )
)

(define-public (update-member-status (member principal) (new-status uint))
    (let (
        (member-data (unwrap! (get-member member) err-not-member))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set members
            { member: member }
            (merge member-data { status: new-status })
        )
        (ok true)
    )
)

(define-public (withdraw-cooperative-funds (recipient principal) (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= amount (var-get cooperative-treasury)) err-insufficient-balance)
        (try! (as-contract (stx-transfer? amount tx-sender recipient)))
        (var-set cooperative-treasury (- (var-get cooperative-treasury) amount))
        (ok true)
    )
)

;; title: cooperative-member-manager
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

