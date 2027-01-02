--!strict
-- [[ config ]]

-- configuration
local CONFIG = {
  buildEvidence = {
    placeId = 12979690461,
    placeVersion = 7242,
    archive = "SrcDump_12979690461_1798591003.zip",
    sha256 = "f6062c635763955720b911187093bf07498f1691fb6d37179e0397c6cb018098",
    nativeGapSource = "0862 DeflectAbility.Deflect",
    buttonSource = "0853 AbilityBase.StandardAbilityInterface; 0164 TrainingAreaClient",
  },
  blockButtonPath = "Interface/HUD/Bottom/Abilities/Deflect/Button",
  mobileBlockButtonPath = "Interface/MobileUI/Buttons/Jump/BLOCK/Button",
  autoUpdateInterval = 10,
  defaultCps = 50,
  nativeClickGap = 0.008,
  dashDuration = 0.2,
  spamWindowFactor = 0.7,
  muteSwordSounds = false,
  reduceCosmeticVFX = true,
  trainGap = 0.03,
  maxFrameCompensation = 0.1,
  matchAge = 0.5,
  trainAge = 0.6,
  step = 1 / 120,
  radius = 9,
  maxRadius = 16,
  rallyAge = 2,
  naturalLead = 0.035,
  auxWindowFactor = 0.45,
  targetPredictionMaxAge = 0.10,
  targetPredictionAngleGap = 0.06,
  targetPredictionDistanceGap = 2,
}
