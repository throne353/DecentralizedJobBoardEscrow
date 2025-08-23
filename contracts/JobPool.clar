;; File: contracts/JobPool.clar

;; ------------------------------------------------------------
;; Decentralized Job Board with Milestone Escrow & Arbitration
;; ------------------------------------------------------------
;; - Clients post jobs with budget & deadline, fund escrow in STX
;; - Freelancers bid; client accepts one bid to form a contract
;; - Milestones (N) with per-milestone amounts
;; - Client approves/rejects milestone releases; auto-release on timeout
;; - Either party can open a dispute; arbitrators vote; majority wins
;; - Arbitrators register by staking; they earn a small fee per resolved case
;; - Clear events, robust checks, and simple read-only views

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Errors
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-constant ERR-NOT-AUTH (err u100))
(define-constant ERR-BAD-PARAM (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-ALREADY-DONE (err u103))
(define-constant ERR-INSUFFICIENT (err u104))
(define-constant ERR-NO-ESCROW (err u105))
(define-constant ERR-NO-BID (err u106))
(define-constant ERR-NOT-ASSIGNEE (err u107))
(define-constant ERR-NOT-CLIENT (err u108))
(define-constant ERR-DISPUTE-ACTIVE (err u109))
(define-constant ERR-NO-DISPUTE (err u110))
(define-constant ERR-NOT-ARBITER (err u111))
(define-constant ERR-ALREADY-VOTED (err u112))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Params
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-data-var admin principal tx-sender)
(define-data-var fee-bps uint u100) ;; 1% protocol fee on payouts
(define-data-var arb-stake uint u1000) ;; STX stake to become arbitrator
(define-data-var arb-fee uint u50) ;; flat fee paid to arbitrators per dispute (split)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Models
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-data-var job-counter uint u0)
(define-data-var dispute-counter uint u0)

(define-map jobs
    uint
    {
        client: principal,
        title: (string-ascii 80),
        description: (string-utf8 400),
        budget: uint,
        deadline: uint,
        milestones: uint,
        milestone-amt: uint, ;; equal share per milestone for simplicity
        funded: uint, ;; total escrow funded
        assignee: (optional principal),
        open: bool,
        created: uint,
    }
)

(define-map bids
    {
        job-id: uint,
        bidder: principal,
    }
    {
        amount: uint,
        message: (string-utf8 200),
        created: uint,
    }
)

(define-map escrows
    uint
    {
        released: uint, ;; sum released to freelancer
        current-milestone: uint,
        last-action: uint, ;; block of last interaction
        locked: bool, ;; true if dispute open
    }
)

(define-map disputes
    uint
    {
        job-id: uint,
        opener: principal,
        reason: (string-utf8 200),
        votes-freelancer: uint,
        votes-client: uint,
        resolved: bool,
        winner: (optional principal),
        created: uint,
    }
)

(define-map votes
    {
        dispute-id: uint,
        arbiter: principal,
    }
    bool
)

(define-map arbiters
    principal
    { staked: uint }
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Events
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-data-var event-counter uint u0)

(define-private (emit-job-created
        (id uint)
        (job-client principal)
        (budget uint)
    )
    (print {
        type: "job-created",
        id: id,
        client: job-client,
        budget: budget,
    })
)

(define-private (emit-job-funded
        (id uint)
        (from principal)
        (amount uint)
    )
    (print {
        type: "job-funded",
        id: id,
        from: from,
        amount: amount,
    })
)

(define-private (emit-bid-submitted
        (id uint)
        (freelancer principal)
        (amount uint)
    )
    (print {
        type: "bid-submitted",
        id: id,
        freelancer: freelancer,
        amount: amount,
    })
)

(define-private (emit-bid-accepted
        (id uint)
        (freelancer principal)
    )
    (print {
        type: "bid-accepted",
        id: id,
        freelancer: freelancer,
    })
)

(define-private (emit-milestone-released
        (id uint)
        (ms uint)
        (amount uint)
    )
    (print {
        type: "milestone-released",
        id: id,
        ms: ms,
        amount: amount,
    })
)

(define-private (emit-job-closed (id uint))
    (print {
        type: "job-closed",
        id: id,
    })
)

(define-private (emit-dispute-opened
        (did uint)
        (job-id uint)
    )
    (print {
        type: "dispute-opened",
        did: did,
        job-id: job-id,
    })
)

(define-private (emit-dispute-voted
        (did uint)
        (arbiter principal)
        (for-freelancer bool)
    )
    (print {
        type: "dispute-voted",
        did: did,
        arbiter: arbiter,
        for-freelancer: for-freelancer,
    })
)

(define-private (emit-dispute-resolved
        (did uint)
        (winner principal)
    )
    (print {
        type: "dispute-resolved",
        did: did,
        winner: winner,
    })
)

(define-private (emit-arbiter-joined
        (who principal)
        (stake uint)
    )
    (print {
        type: "arbiter-joined",
        who: who,
        stake: stake,
    })
)

(define-private (emit-arbiter-exited
        (who principal)
        (stake uint)
    )
    (print {
        type: "arbiter-exited",
        who: who,
        stake: stake,
    })
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Utilities
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-private (only-admin)
    (if (is-eq tx-sender (var-get admin))
        (ok true)
        ERR-NOT-AUTH
    )
)

(define-private (require
        (cond bool)
        (e (response bool uint))
    )
    (if cond
        (ok true)
        e
    )
)

(define-private (get-job-internal (id uint))
    (match (map-get? jobs id)
        job (ok job)
        (err ERR-NOT-FOUND)
    )
)

(define-private (get-escrow (id uint))
    (match (map-get? escrows id)
        escrow (ok escrow)
        (err ERR-NO-ESCROW)
    )
)

(define-private (client (id uint))
    (get client (unwrap-panic (get-job-internal id)))
)

(define-private (assignee?
        (id uint)
        (who principal)
    )
    (match (get assignee (unwrap-panic (get-job-internal id)))
        a (is-eq a who)
        false
    )
)

(define-private (payout-after-fee (amount uint))
    (- amount (/ (* amount (var-get fee-bps)) u10000))
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Admin
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-public (set-params
        (new-fee-bps uint)
        (new-arb-stake uint)
        (new-arb-fee uint)
    )
    (begin
        (try! (only-admin))
        (asserts! (<= new-fee-bps u1000) ERR-BAD-PARAM) ;; cap 10%
        (var-set fee-bps new-fee-bps)
        (var-set arb-stake new-arb-stake)
        (var-set arb-fee new-arb-fee)
        (ok true)
    )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Arbitrators
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-public (arb-join)
    (begin
        (asserts! (is-none (map-get? arbiters tx-sender)) ERR-ALREADY-DONE)
        (try! (stx-transfer? (var-get arb-stake) tx-sender (as-contract tx-sender)))
        (map-set arbiters tx-sender { staked: (var-get arb-stake) })
        (emit-arbiter-joined tx-sender (var-get arb-stake))
        (ok true)
    )
)

(define-public (arb-exit)
    (match (map-get? arbiters tx-sender)
        info (begin
            (map-delete arbiters tx-sender)
            (try! (stx-transfer? (get staked info) (as-contract tx-sender) tx-sender))
            (emit-arbiter-exited tx-sender (get staked info))
            (ok true)
        )
        ERR-NOT-ARBITER
    )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Job lifecycle
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-public (create-job
        (title (string-ascii 80))
        (desc (string-utf8 400))
        (budget uint)
        (deadline uint)
        (milestones uint)
    )
    (begin
        (asserts! (and (> budget u0) (> milestones u0)) ERR-BAD-PARAM)
        (let ((id (+ (var-get job-counter) u1)))
            (var-set job-counter id)
            (map-set jobs id {
                client: tx-sender,
                title: title,
                description: desc,
                budget: budget,
                deadline: deadline,
                milestones: milestones,
                milestone-amt: (/ budget milestones),
                funded: u0,
                assignee: none,
                open: true,
                created: stacks-block-height,
            })
            (emit-job-created id tx-sender budget)
            (ok id)
        )
    )
)

(define-public (fund-job
        (id uint)
        (amount uint)
    )
    (let ((j (unwrap! (get-job-internal id) ERR-NOT-FOUND)))
        (asserts! (is-eq (get client j) tx-sender) ERR-NOT-CLIENT)
        (asserts! (get open j) ERR-ALREADY-DONE)
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        (map-set jobs id (merge j { funded: (+ (get funded j) amount) }))
        (emit-job-funded id tx-sender amount)
        (ok (get funded (unwrap-panic (get-job-internal id))))
    )
)

(define-public (submit-bid
        (id uint)
        (amount uint)
        (message (string-utf8 200))
    )
    (let ((j (unwrap! (get-job-internal id) ERR-NOT-FOUND)))
        (asserts! (get open j) ERR-ALREADY-DONE)
        (map-set bids {
            job-id: id,
            bidder: tx-sender,
        } {
            amount: amount,
            message: message,
            created: stacks-block-height,
        })
        (emit-bid-submitted id tx-sender amount)
        (ok true)
    )
)

(define-public (accept-bid
        (id uint)
        (bidder principal)
    )
    (let ((j (unwrap! (get-job-internal id) ERR-NOT-FOUND)))
        (asserts! (is-eq (get client j) tx-sender) ERR-NOT-CLIENT)
        (asserts! (get open j) ERR-ALREADY-DONE)
        (let ((b (unwrap!
                (map-get? bids {
                    job-id: id,
                    bidder: bidder,
                })
                ERR-NO-BID
            )))
            (asserts! (>= (get funded j) (get budget j)) ERR-INSUFFICIENT)
            (map-set jobs id
                (merge j {
                    assignee: (some bidder),
                    open: false,
                })
            )
            (map-set escrows id {
                released: u0,
                current-milestone: u1,
                last-action: stacks-block-height,
                locked: false,
            })
            (emit-bid-accepted id bidder)
            (ok true)
        )
    )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Escrow & Milestones
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-public (request-release (id uint))
    (let (
            (j (unwrap! (get-job-internal id) ERR-NOT-FOUND))
            (e (unwrap! (get-escrow id) ERR-NO-ESCROW))
        )
        (asserts! (assignee? id tx-sender) ERR-NOT-ASSIGNEE)
        (asserts! (not (get locked (unwrap! (get-escrow id) ERR-NO-ESCROW)))
            ERR-DISPUTE-ACTIVE
        )
        (ok (get current-milestone e))
    )
)

(define-public (approve-release (id uint))
    (let (
            (j (unwrap! (get-job-internal id) ERR-NOT-FOUND))
            (e (unwrap! (get-escrow id) ERR-NO-ESCROW))
        )
        (asserts! (is-eq (get client j) tx-sender) ERR-NOT-CLIENT)
        (asserts! (not (get locked e)) ERR-DISPUTE-ACTIVE)
        (let (
                (ms (get current-milestone e))
                (amt (get milestone-amt j))
            )
            (asserts! (<= ms (get milestones j)) ERR-BAD-PARAM)
            (let ((net (payout-after-fee amt)))
                (try! (stx-transfer? net (as-contract tx-sender)
                    (unwrap! (get assignee j) ERR-NOT-ASSIGNEE)
                ))
                (let ((fee (- amt net)))
                    (try! (stx-transfer? fee (as-contract tx-sender) (var-get admin)))
                )
                (map-set escrows id
                    (merge e {
                        released: (+ (get released e) amt),
                        current-milestone: (+ ms u1),
                        last-action: stacks-block-height,
                    })
                )
                (emit-milestone-released id ms amt)
                (if (> (+ ms u1) (get milestones j))
                    (begin
                        (emit-job-closed id)
                        (ok true)
                    )
                    (ok true)
                )
            )
        )
    )
)

(define-public (auto-release-on-timeout
        (id uint)
        (timeout uint)
    )
    (let (
            (j (unwrap! (get-job-internal id) ERR-NOT-FOUND))
            (e (unwrap! (get-escrow id) ERR-NO-ESCROW))
        )
        (asserts! (assignee? id tx-sender) ERR-NOT-ASSIGNEE)
        (asserts! (not (get locked e)) ERR-DISPUTE-ACTIVE)
        (asserts! (>= (- stacks-block-height (get last-action e)) timeout)
            ERR-BAD-PARAM
        )
        (let (
                (ms (get current-milestone e))
                (amt (get milestone-amt j))
            )
            (let ((net (payout-after-fee amt)))
                (try! (stx-transfer? net (as-contract tx-sender) tx-sender))
                (let ((fee (- amt net)))
                    (try! (stx-transfer? fee (as-contract tx-sender) (var-get admin)))
                )
                (map-set escrows id
                    (merge e {
                        released: (+ (get released e) amt),
                        current-milestone: (+ ms u1),
                        last-action: stacks-block-height,
                    })
                )
                (emit-milestone-released id ms amt)
                (ok true)
            )
        )
    )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Dispute & Arbitration
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-public (open-dispute
        (id uint)
        (reason (string-utf8 200))
    )
    (let (
            (j (unwrap! (get-job-internal id) ERR-NOT-FOUND))
            (e (unwrap! (get-escrow id) ERR-NO-ESCROW))
        )
        (asserts! (or (is-eq (get client j) tx-sender) (assignee? id tx-sender))
            ERR-NOT-AUTH
        )
        (asserts! (not (get locked e)) ERR-DISPUTE-ACTIVE)
        (let ((did (+ (var-get dispute-counter) u1)))
            (var-set dispute-counter did)
            (map-set escrows id (merge e { locked: true }))
            (map-set disputes did {
                job-id: id,
                opener: tx-sender,
                reason: reason,
                votes-freelancer: u0,
                votes-client: u0,
                resolved: false,
                winner: none,
                created: stacks-block-height,
            })
            (emit-dispute-opened did id)
            (ok did)
        )
    )
)

(define-public (vote-dispute
        (did uint)
        (for-freelancer bool)
    )
    (match (map-get? disputes did)
        d (begin
            (asserts! (is-some (map-get? arbiters tx-sender)) ERR-NOT-ARBITER)
            (asserts! (not (get resolved d)) ERR-ALREADY-DONE)
            (asserts!
                (is-none (map-get? votes {
                    dispute-id: did,
                    arbiter: tx-sender,
                }))
                ERR-ALREADY-VOTED
            )
            (map-set votes {
                dispute-id: did,
                arbiter: tx-sender,
            }
                true
            )
            (map-set disputes did
                (merge d {
                    votes-freelancer: (if for-freelancer
                        (+ (get votes-freelancer d) u1)
                        (get votes-freelancer d)
                    ),
                    votes-client: (if (not for-freelancer)
                        (+ (get votes-client d) u1)
                        (get votes-client d)
                    ),
                })
            )
            (emit-dispute-voted did tx-sender for-freelancer)
            (ok true)
        )
        ERR-NOT-FOUND
    )
)

(define-public (resolve-dispute (did uint))
    (match (map-get? disputes did)
        d (let (
                (jid (get job-id d))
                (j (unwrap! (map-get? jobs jid) ERR-NOT-FOUND))
                (e (unwrap! (get-escrow jid) ERR-NO-ESCROW))
            )
            (asserts! (not (get resolved d)) ERR-ALREADY-DONE)
            (let (
                    (fr (get votes-freelancer d))
                    (cl (get votes-client d))
                )
                (if (> fr cl)
                    ;; Freelancer wins - release milestone payment
                    (let (
                            (ms (get current-milestone e))
                            (amt (get milestone-amt j))
                            (net (payout-after-fee amt))
                            (assignee-principal (unwrap! (get assignee j) ERR-NOT-ASSIGNEE))
                        )
                        (try! (stx-transfer? net (as-contract tx-sender)
                            assignee-principal
                        ))
                        (try! (stx-transfer? (- amt net) (as-contract tx-sender)
                            (var-get admin)
                        ))
                        (map-set escrows jid
                            (merge e {
                                released: (+ (get released e) amt),
                                current-milestone: (+ ms u1),
                                last-action: stacks-block-height,
                                locked: false,
                            })
                        )
                        (map-set disputes did
                            (merge d {
                                resolved: true,
                                winner: (some assignee-principal),
                            })
                        )
                        (emit-dispute-resolved did assignee-principal)
                        (ok true)
                    )
                    ;; Client wins - no payment, unlock escrow
                    (begin
                        (map-set escrows jid
                            (merge e {
                                current-milestone: (+ (get current-milestone e) u1),
                                last-action: stacks-block-height,
                                locked: false,
                            })
                        )
                        (map-set disputes did
                            (merge d {
                                resolved: true,
                                winner: (some (get client j)),
                            })
                        )
                        (emit-dispute-resolved did (get client j))
                        (ok true)
                    )
                )
            )
        )
        ERR-NOT-FOUND
    )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
;; Views
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;; 
(define-read-only (get-job (id uint))
    (map-get? jobs id)
)

(define-read-only (get-bid
        (id uint)
        (bidder principal)
    )
    (map-get? bids {
        job-id: id,
        bidder: bidder,
    })
)

(define-read-only (get-escrow-view (id uint))
    (map-get? escrows id)
)

(define-read-only (get-dispute (did uint))
    (map-get? disputes did)
)

(define-read-only (is-arbiter (who principal))
    (ok (is-some (map-get? arbiters who)))
)

(define-read-only (params)
    (ok {
        fee-bps: (var-get fee-bps),
        arb-stake: (var-get arb-stake),
        arb-fee: (var-get arb-fee),
    })
)

(define-read-only (get-job-counter)
    (var-get job-counter)
)

(define-read-only (get-dispute-counter)
    (var-get dispute-counter)
)
