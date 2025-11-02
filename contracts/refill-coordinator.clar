;; Prescription Refill Coordinator Contract
;; Manages automated medication refills between patients, doctors, and pharmacies

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-not-authorized (err u100))
(define-constant err-prescription-not-found (err u101))
(define-constant err-prescription-exists (err u102))
(define-constant err-invalid-doctor (err u103))
(define-constant err-invalid-pharmacy (err u104))
(define-constant err-refill-not-found (err u105))
(define-constant err-already-approved (err u106))
(define-constant err-already-fulfilled (err u107))
(define-constant err-invalid-status (err u108))

;; Data structures
(define-map doctors
  principal
  {
    name: (string-utf8 100),
    license-number: (string-ascii 50),
    registered-at: uint,
    active: bool
  }
)

(define-map pharmacies
  principal
  {
    name: (string-utf8 100),
    address: (string-utf8 200),
    registered-at: uint,
    active: bool
  }
)

(define-map prescriptions
  { patient: principal, prescription-id: uint }
  {
    doctor: principal,
    medication: (string-utf8 100),
    dosage: (string-ascii 50),
    frequency: (string-ascii 50),
    refills-allowed: uint,
    refills-remaining: uint,
    issued-at: uint,
    expires-at: uint,
    active: bool
  }
)

(define-map prescription-counter principal uint)

(define-map refill-requests
  { patient: principal, refill-id: uint }
  {
    prescription-id: uint,
    pharmacy: principal,
    requested-at: uint,
    approved-by-doctor: bool,
    approved-at: uint,
    fulfilled: bool,
    fulfilled-at: uint,
    pickup-scheduled: uint,
    status: (string-ascii 20)
  }
)

(define-map refill-counter principal uint)

(define-map adherence-records
  { patient: principal, prescription-id: uint, record-id: uint }
  {
    refill-id: uint,
    picked-up: bool,
    pickup-date: uint,
    missed: bool,
    notes: (string-utf8 256)
  }
)

(define-map adherence-counter { patient: principal, prescription-id: uint } uint)

(define-map patient-profiles
  principal
  {
    registered-at: uint,
    total-prescriptions: uint,
    total-refills: uint,
    adherence-score: uint
  }
)

;; Private functions
(define-private (get-next-prescription-id (patient principal))
  (let
    ((current-count (default-to u0 (map-get? prescription-counter patient))))
    (begin
      (map-set prescription-counter patient (+ current-count u1))
      current-count
    )
  )
)

(define-private (get-next-refill-id (patient principal))
  (let
    ((current-count (default-to u0 (map-get? refill-counter patient))))
    (begin
      (map-set refill-counter patient (+ current-count u1))
      current-count
    )
  )
)

(define-private (get-next-adherence-record-id (patient principal) (prescription-id uint))
  (let
    ((current-count (default-to u0 (map-get? adherence-counter { patient: patient, prescription-id: prescription-id }))))
    (begin
      (map-set adherence-counter { patient: patient, prescription-id: prescription-id } (+ current-count u1))
      current-count
    )
  )
)

;; Public functions

;; Register doctor
(define-public (register-doctor (name (string-utf8 100)) (license-number (string-ascii 50)))
  (begin
    (map-set doctors tx-sender {
      name: name,
      license-number: license-number,
      registered-at: block-height,
      active: true
    })
    (ok true)
  )
)

;; Register pharmacy
(define-public (register-pharmacy (name (string-utf8 100)) (address (string-utf8 200)))
  (begin
    (map-set pharmacies tx-sender {
      name: name,
      address: address,
      registered-at: block-height,
      active: true
    })
    (ok true)
  )
)

;; Register patient profile
(define-public (register-patient)
  (begin
    (map-set patient-profiles tx-sender {
      registered-at: block-height,
      total-prescriptions: u0,
      total-refills: u0,
      adherence-score: u100
    })
    (ok true)
  )
)

;; Issue prescription (doctor only)
(define-public (issue-prescription
  (patient principal)
  (medication (string-utf8 100))
  (dosage (string-ascii 50))
  (frequency (string-ascii 50))
  (refills-allowed uint)
  (expires-at uint))
  (let
    (
      (doctor-info (map-get? doctors tx-sender))
      (prescription-id (get-next-prescription-id patient))
    )
    (if (is-none doctor-info)
      err-invalid-doctor
      (begin
        (map-set prescriptions
          { patient: patient, prescription-id: prescription-id }
          {
            doctor: tx-sender,
            medication: medication,
            dosage: dosage,
            frequency: frequency,
            refills-allowed: refills-allowed,
            refills-remaining: refills-allowed,
            issued-at: block-height,
            expires-at: expires-at,
            active: true
          }
        )
        (ok prescription-id)
      )
    )
  )
)

;; Request refill (patient)
(define-public (request-refill
  (prescription-id uint)
  (pharmacy principal)
  (pickup-scheduled uint))
  (let
    (
      (prescription (unwrap! (map-get? prescriptions { patient: tx-sender, prescription-id: prescription-id })
        err-prescription-not-found))
      (pharmacy-info (unwrap! (map-get? pharmacies pharmacy) err-invalid-pharmacy))
      (refill-id (get-next-refill-id tx-sender))
    )
    (if (and
          (get active prescription)
          (> (get refills-remaining prescription) u0)
          (<= block-height (get expires-at prescription)))
      (begin
        (map-set refill-requests
          { patient: tx-sender, refill-id: refill-id }
          {
            prescription-id: prescription-id,
            pharmacy: pharmacy,
            requested-at: block-height,
            approved-by-doctor: false,
            approved-at: u0,
            fulfilled: false,
            fulfilled-at: u0,
            pickup-scheduled: pickup-scheduled,
            status: "pending"
          }
        )
        (ok refill-id)
      )
      err-invalid-status
    )
  )
)

;; Approve refill (doctor)
(define-public (approve-refill (patient principal) (refill-id uint))
  (let
    (
      (refill (unwrap! (map-get? refill-requests { patient: patient, refill-id: refill-id })
        err-refill-not-found))
      (prescription (unwrap! (map-get? prescriptions
        { patient: patient, prescription-id: (get prescription-id refill) })
        err-prescription-not-found))
    )
    (if (and
          (is-eq tx-sender (get doctor prescription))
          (not (get approved-by-doctor refill)))
      (begin
        (map-set refill-requests
          { patient: patient, refill-id: refill-id }
          (merge refill {
            approved-by-doctor: true,
            approved-at: block-height,
            status: "approved"
          })
        )
        (ok true)
      )
      err-not-authorized
    )
  )
)

;; Fulfill refill (pharmacy)
(define-public (fulfill-refill (patient principal) (refill-id uint))
  (let
    (
      (refill (unwrap! (map-get? refill-requests { patient: patient, refill-id: refill-id })
        err-refill-not-found))
      (prescription (unwrap! (map-get? prescriptions
        { patient: patient, prescription-id: (get prescription-id refill) })
        err-prescription-not-found))
    )
    (if (and
          (is-eq tx-sender (get pharmacy refill))
          (get approved-by-doctor refill)
          (not (get fulfilled refill)))
      (begin
        (map-set refill-requests
          { patient: patient, refill-id: refill-id }
          (merge refill {
            fulfilled: true,
            fulfilled-at: block-height,
            status: "fulfilled"
          })
        )
        (map-set prescriptions
          { patient: patient, prescription-id: (get prescription-id refill) }
          (merge prescription {
            refills-remaining: (- (get refills-remaining prescription) u1)
          })
        )
        (ok true)
      )
      err-not-authorized
    )
  )
)

;; Record medication pickup (pharmacy)
(define-public (record-pickup (patient principal) (refill-id uint))
  (let
    (
      (refill (unwrap! (map-get? refill-requests { patient: patient, refill-id: refill-id })
        err-refill-not-found))
      (adherence-id (get-next-adherence-record-id patient (get prescription-id refill)))
    )
    (if (and
          (is-eq tx-sender (get pharmacy refill))
          (get fulfilled refill))
      (begin
        (map-set adherence-records
          { patient: patient, prescription-id: (get prescription-id refill), record-id: adherence-id }
          {
            refill-id: refill-id,
            picked-up: true,
            pickup-date: block-height,
            missed: false,
            notes: u"Picked up on time"
          }
        )
        (ok true)
      )
      err-not-authorized
    )
  )
)

;; Record missed pickup (doctor or pharmacy)
(define-public (record-missed-pickup
  (patient principal)
  (prescription-id uint)
  (notes (string-utf8 256)))
  (let
    (
      (prescription (unwrap! (map-get? prescriptions { patient: patient, prescription-id: prescription-id })
        err-prescription-not-found))
      (adherence-id (get-next-adherence-record-id patient prescription-id))
    )
    (begin
      (map-set adherence-records
        { patient: patient, prescription-id: prescription-id, record-id: adherence-id }
        {
          refill-id: u0,
          picked-up: false,
          pickup-date: u0,
          missed: true,
          notes: notes
        }
      )
      (ok true)
    )
  )
)

;; Update prescription status (doctor)
(define-public (update-prescription-status (patient principal) (prescription-id uint) (active bool))
  (let
    (
      (prescription (unwrap! (map-get? prescriptions { patient: patient, prescription-id: prescription-id })
        err-prescription-not-found))
    )
    (if (is-eq tx-sender (get doctor prescription))
      (begin
        (map-set prescriptions
          { patient: patient, prescription-id: prescription-id }
          (merge prescription { active: active })
        )
        (ok true)
      )
      err-not-authorized
    )
  )
)

;; Read-only functions

(define-read-only (get-doctor (doctor principal))
  (ok (map-get? doctors doctor))
)

(define-read-only (get-pharmacy (pharmacy principal))
  (ok (map-get? pharmacies pharmacy))
)

(define-read-only (get-prescription (patient principal) (prescription-id uint))
  (ok (map-get? prescriptions { patient: patient, prescription-id: prescription-id }))
)

(define-read-only (get-prescription-count (patient principal))
  (ok (default-to u0 (map-get? prescription-counter patient)))
)

(define-read-only (get-refill-request (patient principal) (refill-id uint))
  (ok (map-get? refill-requests { patient: patient, refill-id: refill-id }))
)

(define-read-only (get-refill-count (patient principal))
  (ok (default-to u0 (map-get? refill-counter patient)))
)

(define-read-only (get-adherence-record
  (patient principal)
  (prescription-id uint)
  (record-id uint))
  (ok (map-get? adherence-records
    { patient: patient, prescription-id: prescription-id, record-id: record-id }))
)

(define-read-only (get-patient-profile (patient principal))
  (ok (map-get? patient-profiles patient))
)

(define-read-only (is-prescription-active (patient principal) (prescription-id uint))
  (match (map-get? prescriptions { patient: patient, prescription-id: prescription-id })
    prescription
      (ok (and
        (get active prescription)
        (<= block-height (get expires-at prescription))
        (> (get refills-remaining prescription) u0)
      ))
    (ok false)
  )
)

(define-read-only (is-refill-approved (patient principal) (refill-id uint))
  (match (map-get? refill-requests { patient: patient, refill-id: refill-id })
    refill
      (ok (get approved-by-doctor refill))
    (ok false)
  )
)


;; title: refill-coordinator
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

