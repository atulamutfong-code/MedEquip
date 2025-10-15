;; Equipment Registry Contract
;; Manages hospital registration and medical equipment inventory tracking

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_HOSPITAL_NOT_FOUND (err u101))
(define-constant ERR_EQUIPMENT_NOT_FOUND (err u102))
(define-constant ERR_HOSPITAL_ALREADY_EXISTS (err u103))
(define-constant ERR_EQUIPMENT_ALREADY_EXISTS (err u104))
(define-constant ERR_INVALID_STATUS (err u105))
(define-constant ERR_INVALID_HOSPITAL_TYPE (err u106))
(define-constant ERR_INVALID_EQUIPMENT_TYPE (err u107))
(define-constant ERR_MAINTENANCE_OVERDUE (err u108))
(define-constant ERR_NOT_HOSPITAL_OWNER (err u109))

;; Equipment status constants
(define-constant STATUS_AVAILABLE "available")
(define-constant STATUS_LEASED "leased")
(define-constant STATUS_MAINTENANCE "maintenance")
(define-constant STATUS_RETIRED "retired")

;; Hospital types
(define-constant HOSPITAL_TYPE_GENERAL "general")
(define-constant HOSPITAL_TYPE_SPECIALTY "specialty")
(define-constant HOSPITAL_TYPE_CLINIC "clinic")
(define-constant HOSPITAL_TYPE_EMERGENCY "emergency")

;; Data Variables
(define-data-var next-hospital-id uint u1)
(define-data-var next-equipment-id uint u1)
(define-data-var total-hospitals uint u0)
(define-data-var total-equipment uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
;; Hospital information: hospital-id -> hospital data
(define-map hospitals uint {
    owner: principal,
    name: (string-ascii 100),
    hospital-type: (string-ascii 20),
    location: (string-ascii 100),
    license-number: (string-ascii 50),
    registration-block: uint,
    reputation-score: uint,
    total-equipment: uint,
    active-leases: uint,
    is-verified: bool,
    is-active: bool
})

;; Equipment information: equipment-id -> equipment data
(define-map equipment uint {
    hospital-id: uint,
    name: (string-ascii 100),
    equipment-type: (string-ascii 50),
    model: (string-ascii 50),
    manufacturer: (string-ascii 50),
    serial-number: (string-ascii 50),
    purchase-date: uint,
    last-maintenance: uint,
    next-maintenance: uint,
    status: (string-ascii 20),
    daily-rate: uint,
    condition-score: uint,
    total-lease-days: uint,
    description: (string-ascii 200)
})

;; Hospital ownership mapping: principal -> hospital-id
(define-map hospital-owners principal uint)

;; Equipment search mappings
(define-map equipment-by-type (string-ascii 50) (list 100 uint))
(define-map equipment-by-hospital uint (list 50 uint))

;; Maintenance records: equipment-id -> maintenance history
(define-map maintenance-records uint {
    last-service-date: uint,
    next-service-due: uint,
    service-provider: (string-ascii 100),
    maintenance-cost: uint,
    notes: (string-ascii 300)
})

;; Hospital statistics
(define-map hospital-stats uint {
    total-revenue: uint,
    successful-leases: uint,
    cancelled-leases: uint,
    average-rating: uint,
    equipment-uptime: uint
})

;; Read-only functions
(define-read-only (get-hospital-info (hospital-id uint))
    (map-get? hospitals hospital-id)
)

(define-read-only (get-equipment-info (equipment-id uint))
    (map-get? equipment equipment-id)
)

(define-read-only (get-hospital-by-owner (owner principal))
    (match (map-get? hospital-owners owner)
        hospital-id (map-get? hospitals hospital-id)
        none
    )
)

(define-read-only (get-equipment-by-hospital (hospital-id uint))
    (default-to (list) (map-get? equipment-by-hospital hospital-id))
)

(define-read-only (get-equipment-by-type (equipment-type (string-ascii 50)))
    (default-to (list) (map-get? equipment-by-type equipment-type))
)

(define-read-only (get-maintenance-info (equipment-id uint))
    (map-get? maintenance-records equipment-id)
)

(define-read-only (get-hospital-stats (hospital-id uint))
    (default-to 
        {total-revenue: u0, successful-leases: u0, cancelled-leases: u0, average-rating: u0, equipment-uptime: u0}
        (map-get? hospital-stats hospital-id)
    )
)

(define-read-only (get-total-hospitals)
    (var-get total-hospitals)
)

(define-read-only (get-total-equipment)
    (var-get total-equipment)
)

(define-read-only (is-hospital-owner (user principal) (hospital-id uint))
    (match (map-get? hospitals hospital-id)
        hospital (is-eq (get owner hospital) user)
        false
    )
)

(define-read-only (get-available-equipment (equipment-type (string-ascii 50)))
    (filter is-equipment-available (get-equipment-by-type equipment-type))
)

(define-read-only (is-equipment-available (equipment-id uint))
    (match (map-get? equipment equipment-id)
        equip (is-eq (get status equip) STATUS_AVAILABLE)
        false
    )
)

(define-read-only (get-equipment-daily-rate (equipment-id uint))
    (match (map-get? equipment equipment-id)
        equip (get daily-rate equip)
        u0
    )
)

;; Public functions
;; Register a new hospital in the network
(define-public (register-hospital 
    (name (string-ascii 100))
    (hospital-type (string-ascii 20))
    (location (string-ascii 100))
    (license-number (string-ascii 50))
)
    (let (
        (caller tx-sender)
        (hospital-id (var-get next-hospital-id))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-none (map-get? hospital-owners caller)) ERR_HOSPITAL_ALREADY_EXISTS)
        (asserts! (is-valid-hospital-type hospital-type) ERR_INVALID_HOSPITAL_TYPE)
        
        ;; Create the hospital record
        (map-set hospitals hospital-id {
            owner: caller,
            name: name,
            hospital-type: hospital-type,
            location: location,
            license-number: license-number,
            registration-block: burn-block-height,
            reputation-score: u100, ;; Start with perfect score
            total-equipment: u0,
            active-leases: u0,
            is-verified: false, ;; Requires verification
            is-active: true
        })
        
        ;; Link owner to hospital
        (map-set hospital-owners caller hospital-id)
        
        ;; Initialize hospital stats
        (map-set hospital-stats hospital-id {
            total-revenue: u0,
            successful-leases: u0,
            cancelled-leases: u0,
            average-rating: u0,
            equipment-uptime: u100
        })
        
        ;; Update counters
        (var-set next-hospital-id (+ hospital-id u1))
        (var-set total-hospitals (+ (var-get total-hospitals) u1))
        
        (print {action: "hospital-registered", hospital-id: hospital-id, name: name, owner: caller})
        (ok hospital-id)
    )
)

;; Add medical equipment to a hospital's inventory
(define-public (add-equipment 
    (name (string-ascii 100))
    (equipment-type (string-ascii 50))
    (model (string-ascii 50))
    (manufacturer (string-ascii 50))
    (serial-number (string-ascii 50))
    (daily-rate uint)
    (description (string-ascii 200))
)
    (let (
        (caller tx-sender)
        (equipment-id (var-get next-equipment-id))
        (hospital-id (unwrap! (map-get? hospital-owners caller) ERR_HOSPITAL_NOT_FOUND))
        (hospital (unwrap! (map-get? hospitals hospital-id) ERR_HOSPITAL_NOT_FOUND))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (get is-active hospital) ERR_HOSPITAL_NOT_FOUND)
        (asserts! (> daily-rate u0) ERR_INVALID_STATUS)
        
        ;; Create equipment record
        (map-set equipment equipment-id {
            hospital-id: hospital-id,
            name: name,
            equipment-type: equipment-type,
            model: model,
            manufacturer: manufacturer,
            serial-number: serial-number,
            purchase-date: burn-block-height,
            last-maintenance: burn-block-height,
            next-maintenance: (+ burn-block-height u2160), ;; 30 days
            status: STATUS_AVAILABLE,
            daily-rate: daily-rate,
            condition-score: u100, ;; Perfect condition initially
            total-lease-days: u0,
            description: description
        })
        
        ;; Initialize maintenance record
        (map-set maintenance-records equipment-id {
            last-service-date: burn-block-height,
            next-service-due: (+ burn-block-height u2160),
            service-provider: "Initial Setup",
            maintenance-cost: u0,
            notes: "Equipment added to inventory"
        })
        
        ;; Update hospital equipment count
        (map-set hospitals hospital-id 
            (merge hospital {total-equipment: (+ (get total-equipment hospital) u1)})
        )
        
        ;; Add to equipment-by-hospital mapping
        (let (
            (current-equipment (get-equipment-by-hospital hospital-id))
            (updated-equipment (unwrap! (as-max-len? (append current-equipment equipment-id) u50) ERR_EQUIPMENT_ALREADY_EXISTS))
        )
            (map-set equipment-by-hospital hospital-id updated-equipment)
        )
        
        ;; Add to equipment-by-type mapping
        (let (
            (current-type-equipment (get-equipment-by-type equipment-type))
            (updated-type-equipment (unwrap! (as-max-len? (append current-type-equipment equipment-id) u100) ERR_EQUIPMENT_ALREADY_EXISTS))
        )
            (map-set equipment-by-type equipment-type updated-type-equipment)
        )
        
        ;; Update counters
        (var-set next-equipment-id (+ equipment-id u1))
        (var-set total-equipment (+ (var-get total-equipment) u1))
        
        (print {action: "equipment-added", equipment-id: equipment-id, hospital-id: hospital-id, type: equipment-type})
        (ok equipment-id)
    )
)

;; Update equipment availability status
(define-public (update-equipment-status (equipment-id uint) (new-status (string-ascii 20)))
    (let (
        (caller tx-sender)
        (equipment-data (unwrap! (map-get? equipment equipment-id) ERR_EQUIPMENT_NOT_FOUND))
        (hospital-id (get hospital-id equipment-data))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-hospital-owner caller hospital-id) ERR_NOT_HOSPITAL_OWNER)
        (asserts! (is-valid-status new-status) ERR_INVALID_STATUS)
        
        ;; Update equipment status
        (map-set equipment equipment-id 
            (merge equipment-data {status: new-status})
        )
        
        (print {action: "status-updated", equipment-id: equipment-id, new-status: new-status})
        (ok true)
    )
)

;; Schedule equipment maintenance
(define-public (schedule-maintenance 
    (equipment-id uint)
    (service-provider (string-ascii 100))
    (estimated-cost uint)
    (notes (string-ascii 300))
)
    (let (
        (caller tx-sender)
        (equipment-data (unwrap! (map-get? equipment equipment-id) ERR_EQUIPMENT_NOT_FOUND))
        (hospital-id (get hospital-id equipment-data))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-hospital-owner caller hospital-id) ERR_NOT_HOSPITAL_OWNER)
        
        ;; Update equipment to maintenance status
        (map-set equipment equipment-id 
            (merge equipment-data {
                status: STATUS_MAINTENANCE,
                last-maintenance: burn-block-height,
                next-maintenance: (+ burn-block-height u2160) ;; 30 days from now
            })
        )
        
        ;; Update maintenance records
        (map-set maintenance-records equipment-id {
            last-service-date: burn-block-height,
            next-service-due: (+ burn-block-height u2160),
            service-provider: service-provider,
            maintenance-cost: estimated-cost,
            notes: notes
        })
        
        (print {action: "maintenance-scheduled", equipment-id: equipment-id, provider: service-provider})
        (ok true)
    )
)

;; Complete equipment maintenance
(define-public (complete-maintenance (equipment-id uint) (condition-score uint))
    (let (
        (caller tx-sender)
        (equipment-data (unwrap! (map-get? equipment equipment-id) ERR_EQUIPMENT_NOT_FOUND))
        (hospital-id (get hospital-id equipment-data))
    )
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        (asserts! (is-hospital-owner caller hospital-id) ERR_NOT_HOSPITAL_OWNER)
        (asserts! (is-eq (get status equipment-data) STATUS_MAINTENANCE) ERR_INVALID_STATUS)
        (asserts! (<= condition-score u100) ERR_INVALID_STATUS)
        
        ;; Update equipment back to available with new condition score
        (map-set equipment equipment-id 
            (merge equipment-data {
                status: STATUS_AVAILABLE,
                condition-score: condition-score
            })
        )
        
        (print {action: "maintenance-completed", equipment-id: equipment-id, condition: condition-score})
        (ok true)
    )
)

;; Verify hospital (admin function)
(define-public (verify-hospital (hospital-id uint))
    (let (
        (caller tx-sender)
        (hospital (unwrap! (map-get? hospitals hospital-id) ERR_HOSPITAL_NOT_FOUND))
    )
        (asserts! (is-eq caller CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_NOT_AUTHORIZED)
        
        (map-set hospitals hospital-id 
            (merge hospital {is-verified: true})
        )
        
        (print {action: "hospital-verified", hospital-id: hospital-id})
        (ok true)
    )
)

;; Helper functions
(define-private (is-valid-hospital-type (hospital-type (string-ascii 20)))
    (or 
        (is-eq hospital-type HOSPITAL_TYPE_GENERAL)
        (or 
            (is-eq hospital-type HOSPITAL_TYPE_SPECIALTY)
            (or 
                (is-eq hospital-type HOSPITAL_TYPE_CLINIC)
                (is-eq hospital-type HOSPITAL_TYPE_EMERGENCY)
            )
        )
    )
)

(define-private (is-valid-status (status (string-ascii 20)))
    (or 
        (is-eq status STATUS_AVAILABLE)
        (or 
            (is-eq status STATUS_LEASED)
            (or 
                (is-eq status STATUS_MAINTENANCE)
                (is-eq status STATUS_RETIRED)
            )
        )
    )
)

;; Emergency functions (admin only)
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
    (print "Equipment Registry Contract deployed successfully")
)

;; title: equipment-registry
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

