M3GTRHeat = {
    gearshiftsEnabled = true,
    gearboxEnabled = true,
    popsEnabled = true,
    autoDiscoverModels = true,

    nitrousStateKey = 'xyz_nitrous',

    models = {
        ['ig_sentienkmk4gtr'] = true,
    },

    audibleDistance = 45.0,
    pollIntervalMs = 80,
    discoveryIntervalMs = 750,
    shiftCooldownMs = 220,
    trackingWarmupMs = 400,
    maxTrackedVehicles = 16,

    stationaryLimiter = {
        enabled = true,
        maxEntrySpeed = 0.25,
        maxActiveSpeed = 0.50,
        minThrottle = 0.95,
        minRpm = 0.94,
        dwellMs = 0,
        cycleMs = 85,
        cutMs = 35,
        rpmDrop = 0.04,
        popEveryCycles = 1,
    },

    movingLimiter = {
        enabled = true,
        minThrottle = 0.95,
        minRpm = 0.94,
        cycleMs = 85,
        cutMs = 35,
        rpmDrop = 0.04,
    },

    topSpeedLimiter = {
        enabled = true,
        minRpm = 0.90,
        minSpeed = 30.0,
        minThrottle = 0.9,
        minimumEstimateFraction = 0.85,
        plateauMs = 1400,
        plateauSpeedRange = 0.35,
        releaseSpeedDrop = 1.5,
        rearmMs = 1000,
        maxPitch = 5.0,
        soundEvent = 'M3GTRHEAT_LIMITER_CLICK',
    },

    pops = {
        drivingLimiterIntervalMs = 500,
        volumeDb = 6.0,
        minRpm = 0.55,
        minThrottle = 0.35,
        releaseThrottle = 0.1,
        cooldownMs = 700,
        burstCount = 3,
        burstIntervalMs = 120,
    },

    gearbox = {
        volumeDb = 0.0,
        gearGains = { 0.0, 0.0, 0.20, 0.35, 0.65, 1.0 },
        fadeInMs = 1200,
        fadeOutMs = 350,
        reverseEnabled = true,
        reverseGain = 0.65,
        reverseReferenceRpm = 4500,
        pitchScaleByModel = {
            ['ig_sentienkmk4gtr'] = 1.44,
        },
        effectiveWheelRadius = 0.3305,
        finalDriveRatio = 3.16,
        rpmFilterHz = 2.0,
        referenceRpm = { 6000, 3000, 4000, 4250, 4800, 4800 },
        minimumSpeed = 0.5,
        fullVolumeSpeed = 2.0,
    },
}
