;; Model Registry Contract
;; Manages AI model registration, versioning, performance tracking, and provider reputation

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-insufficient-payment (err u105))
(define-constant err-model-inactive (err u106))

;; Data Variables
(define-data-var model-id-nonce uint u0)
(define-data-var prediction-id-nonce uint u0)
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee

;; Data Maps
(define-map models
  uint
  {
    provider: principal,
    name: (string-ascii 50),
    capabilities: (string-ascii 500),
    version: uint,
    price-per-prediction: uint,
    total-predictions: uint,
    successful-predictions: uint,
    accuracy-score: uint, ;; Stored as percentage (0-100)
    reputation-score: uint, ;; Stored as percentage (0-100)
    active: bool,
    created-at: uint,
    updated-at: uint
  }
)

(define-map model-versions
  { model-id: uint, version: uint }
  {
    capabilities: (string-ascii 500),
    release-notes: (string-ascii 1000),
    deployed-at: uint
  }
)

(define-map predictions
  uint
  {
    model-id: uint,
    requester: principal,
    input-data: (string-ascii 1000),
    result: (optional (string-ascii 1000)),
    payment-amount: uint,
    verified: bool,
    accurate: (optional bool),
    created-at: uint,
    completed-at: (optional uint)
  }
)

(define-map provider-stats
  principal
  {
    total-models: uint,
    total-earnings: uint,
    average-reputation: uint
  }
)

(define-map user-predictions
  principal
  { total-requests: uint, total-spent: uint }
)

;; Read-only functions
(define-read-only (get-model (model-id uint))
  (map-get? models model-id)
)

(define-read-only (get-model-version (model-id uint) (version uint))
  (map-get? model-versions { model-id: model-id, version: version })
)

(define-read-only (get-prediction (prediction-id uint))
  (map-get? predictions prediction-id)
)

(define-read-only (get-provider-stats (provider principal))
  (default-to 
    { total-models: u0, total-earnings: u0, average-reputation: u0 }
    (map-get? provider-stats provider)
  )
)

(define-read-only (get-user-stats (user principal))
  (default-to
    { total-requests: u0, total-spent: u0 }
    (map-get? user-predictions user)
  )
)

(define-read-only (calculate-accuracy (model-id uint))
  (match (map-get? models model-id)
    model-data
      (if (> (get total-predictions model-data) u0)
        (ok (/ (* (get successful-predictions model-data) u100) (get total-predictions model-data)))
        (ok u0)
      )
    (err err-not-found)
  )
)

(define-read-only (get-platform-fee)
  (var-get platform-fee-percentage)
)

;; Public functions
(define-public (register-model (name (string-ascii 50)) (capabilities (string-ascii 500)) (price uint))
  (let
    (
      (new-id (+ (var-get model-id-nonce) u1))
      (provider tx-sender)
    )
    (asserts! (> (len name) u0) err-invalid-input)
    (asserts! (> (len capabilities) u0) err-invalid-input)
    
    (map-set models new-id
      {
        provider: provider,
        name: name,
        capabilities: capabilities,
        version: u1,
        price-per-prediction: price,
        total-predictions: u0,
        successful-predictions: u0,
        accuracy-score: u100,
        reputation-score: u100,
        active: true,
        created-at: stacks-block-height,
        updated-at: stacks-block-height
      }
    )
    
    (map-set model-versions { model-id: new-id, version: u1 }
      {
        capabilities: capabilities,
        release-notes: "Initial version",
        deployed-at: stacks-block-height
      }
    )
    
    (match (map-get? provider-stats provider)
      existing-stats
        (map-set provider-stats provider
          (merge existing-stats { total-models: (+ (get total-models existing-stats) u1) })
        )
      (map-set provider-stats provider
        { total-models: u1, total-earnings: u0, average-reputation: u100 }
      )
    )
    
    (var-set model-id-nonce new-id)
    (ok new-id)
  )
)

(define-public (update-model-version (model-id uint) (new-capabilities (string-ascii 500)) (release-notes (string-ascii 1000)))
  (let
    (
      (model (unwrap! (map-get? models model-id) err-not-found))
      (new-version (+ (get version model) u1))
    )
    (asserts! (is-eq tx-sender (get provider model)) err-unauthorized)
    (asserts! (get active model) err-model-inactive)
    
    (map-set models model-id
      (merge model {
        capabilities: new-capabilities,
        version: new-version,
        updated-at: stacks-block-height
      })
    )
    
    (map-set model-versions { model-id: model-id, version: new-version }
      {
        capabilities: new-capabilities,
        release-notes: release-notes,
        deployed-at: stacks-block-height
      }
    )
    
    (ok new-version)
  )
)

(define-public (request-prediction (model-id uint) (input-data (string-ascii 1000)))
  (let
    (
      (model (unwrap! (map-get? models model-id) err-not-found))
      (prediction-id (+ (var-get prediction-id-nonce) u1))
      (payment-amount (get price-per-prediction model))
    )
    (asserts! (get active model) err-model-inactive)
    (asserts! (> (len input-data) u0) err-invalid-input)
    (asserts! (>= (stx-get-balance tx-sender) payment-amount) err-insufficient-payment)
    
    (try! (stx-transfer? payment-amount tx-sender (as-contract tx-sender)))
    
    (map-set predictions prediction-id
      {
        model-id: model-id,
        requester: tx-sender,
        input-data: input-data,
        result: none,
        payment-amount: payment-amount,
        verified: false,
        accurate: none,
        created-at: stacks-block-height,
        completed-at: none
      }
    )
    
    (match (map-get? user-predictions tx-sender)
      user-stats
        (map-set user-predictions tx-sender
          {
            total-requests: (+ (get total-requests user-stats) u1),
            total-spent: (+ (get total-spent user-stats) payment-amount)
          }
        )
      (map-set user-predictions tx-sender
        { total-requests: u1, total-spent: payment-amount }
      )
    )
    
    (var-set prediction-id-nonce prediction-id)
    (ok prediction-id)
  )
)

(define-public (submit-prediction-result (prediction-id uint) (result (string-ascii 1000)))
  (let
    (
      (prediction (unwrap! (map-get? predictions prediction-id) err-not-found))
      (model (unwrap! (map-get? models (get model-id prediction)) err-not-found))
    )
    (asserts! (is-eq tx-sender (get provider model)) err-unauthorized)
    (asserts! (is-none (get result prediction)) err-already-exists)
    
    (map-set predictions prediction-id
      (merge prediction {
        result: (some result),
        completed-at: (some stacks-block-height)
      })
    )
    
    (ok true)
  )
)

(define-public (verify-prediction (prediction-id uint) (is-accurate bool))
  (let
    (
      (prediction (unwrap! (map-get? predictions prediction-id) err-not-found))
      (model (unwrap! (map-get? models (get model-id prediction)) err-not-found))
      (payment (get payment-amount prediction))
      (platform-fee (/ (* payment (var-get platform-fee-percentage)) u100))
      (provider-payment (- payment platform-fee))
    )
    (asserts! (is-eq tx-sender (get requester prediction)) err-unauthorized)
    (asserts! (not (get verified prediction)) err-already-exists)
    (asserts! (is-some (get result prediction)) err-invalid-input)
    
    (map-set predictions prediction-id
      (merge prediction {
        verified: true,
        accurate: (some is-accurate)
      })
    )
    
    (if is-accurate
      (begin
        (try! (as-contract (stx-transfer? provider-payment tx-sender (get provider model))))
        (map-set models (get model-id prediction)
          (merge model {
            total-predictions: (+ (get total-predictions model) u1),
            successful-predictions: (+ (get successful-predictions model) u1)
          })
        )
        (match (map-get? provider-stats (get provider model))
          stats
            (map-set provider-stats (get provider model)
              (merge stats { total-earnings: (+ (get total-earnings stats) provider-payment) })
            )
          true
        )
      )
      (begin
        (try! (as-contract (stx-transfer? payment tx-sender (get requester prediction))))
        (map-set models (get model-id prediction)
          (merge model { total-predictions: (+ (get total-predictions model) u1) })
        )
      )
    )
    
    (ok true)
  )
)

(define-public (update-model-status (model-id uint) (active bool))
  (let
    (
      (model (unwrap! (map-get? models model-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get provider model)) err-unauthorized)
    
    (map-set models model-id
      (merge model { active: active, updated-at: stacks-block-height })
    )
    
    (ok true)
  )
)

(define-public (update-model-price (model-id uint) (new-price uint))
  (let
    (
      (model (unwrap! (map-get? models model-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get provider model)) err-unauthorized)
    
    (map-set models model-id
      (merge model { price-per-prediction: new-price, updated-at: stacks-block-height })
    )
    
    (ok true)
  )
)

(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u20) err-invalid-input) ;; Max 20% fee
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

;; title: model-registry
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

