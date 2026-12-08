--!nonstrict
-- pathfind: каталог сервисов и событий игры (взят из самого place-файла)
-- сервисы = папки Knit Services, у каждой внутри RE с событиями.
-- нужно, чтобы: (1) подставить сервис скилла, если у него нет атрибута Service,
-- (2) понимать, какие механики в игре есть, и не гадать наугад.

local Services = {}

-- все сервисы игры (навыки персонажей, домены, движение, блок, античит)
Services.LIST = {
	"AbsoluteDestructionService", "AbsoluteService", "AchievementService", "AdaptationService",
	"AmbushService", "AnkleCutterService", "AntiCheatService", "AppetizerService",
	"ArroganceService", "BackstabService", "BeamService", "BigMovesService",
	"BirdControlService", "BlackMucusService", "BleedoutService", "BlindRageService",
	"BlindsideService", "BlockService", "BloodEdgeService", "BloodRainService",
	"BluntCutService", "BluntTraumaService", "BodyDisfigureService", "BodyRepelService",
	"BoostOn2Service", "BoostOnService", "BrothersService", "BruteForceService",
	"BudShotService", "BuildService", "CachedPolicyService", "CandiesService",
	"CaptureService", "CharlesService", "CheapShotService", "ChokeholdService",
	"ChosoService", "CirclingService", "CleaveRushService", "CleaveService",
	"CleavingWhirlService", "CleverService", "ClimaxJumpService", "CollapseService",
	"CopyService", "CopyWheelService", "CouponService", "CreatorService",
	"CrosscutService", "CrushJawService", "CrushingBlowService", "CrushingRushdownService",
	"CursedBudsService", "CursedStrikesService", "CursoryImpactService", "CustomService",
	"DebilitateService", "DebreeService", "DebugService", "DecisiveStrike2Service",
	"DecisiveStrikeService", "DefenseResponseService", "DespairService", "DetachService",
	"DirtyPlayService", "DiscordService", "DismantleService", "DismantleV2Service",
	"DivergentFistService", "DivineDogService", "DivinePummelService", "DomainService",
	"DreamsService", "DroneStrikeService", "DuelService", "EarthquakeService",
	"ElbowDropService", "ElbowRushService", "EmoteService", "EnergyRippleService",
	"EnergySurgeService", "ExecutionService", "ExperienceService", "ExtendSwingService",
	"EyeCatchService", "FaceBlitzService", "FesteringStrikesService", "FeverBreakerService",
	"FinalJudgementService", "FinalShowdownService", "FlameArrowService", "FlashFreezingService",
	"FlecheService", "FlourishService", "FlowerBeamService", "FlowerFieldService",
	"FocusStrikeService", "FurnaceArrowService", "GarageSaleService", "GarudaReboundService",
	"GarudaStabService", "GojoService", "GokuService", "GraniteBlastService",
	"GrappleService", "GreatSerpentService", "GroundPitchService", "GushingWoundService",
	"HadNoIdeaService", "HakariService", "HanamiService", "HandicapService",
	"HarutaService", "HeadSplitterService", "HeatEmissionService", "HeianService",
	"HighTimeService", "HiromiService", "HitboxService", "HollowPurpleService",
	"HomerunService", "HouseService", "IdleTransfigurationService", "IdolDebutService",
	"ImpetusUpdraftService", "InfiniteVoidService", "InterrogateService", "ItadoriService",
	"ItemService", "JoinService", "JudgeReachService", "JusticeServedService",
	"KamehamehaService", "KamutokeService", "KiSpamService", "KnockbackService",
	"KoganeService", "KurourushiService", "LapseBlueMaxService", "LapseBlueService",
	"LassoService", "LeaderboardService", "LitteringService", "LocustService",
	"LoveBeamService", "LuckyRushdownService", "LuckyVolleyService", "MahitoService",
	"MahoragaService", "MahoragaUseService", "MalevolantShrineService", "ManjiKickService",
	"MassBreakerService", "MaxElephantService", "MayhemService", "MechamaruService",
	"MegumiService", "MeiMeiService", "MiracleCannonService", "Mokou1Service",
	"Mokou2Service", "Mokou3Service", "Mokou4Service", "MokouService",
	"MovementService", "MovesetService", "MurmurateService", "MutualLoveService",
	"NanamiService", "NaoyaService", "NepService", "NueService",
	"OutburstService", "OverLuckService", "PebbleThrowService", "PeopleService",
	"PianoDropService", "PiercingBloodService", "PigeonViolaService", "PlasmaWaveService",
	"PoleVaultService", "PressingChargesService", "ProfileCtaService", "ProjectionBreakerService",
	"PuppetBarrageService", "RabbitEscapeService", "RagdollService", "RankedService",
	"RapidPunchesService", "RatioBreakerService", "RedScaleService", "ReggieService",
	"ReserveBallService", "ResoluteSlashService", "ResoluteSwingService", "ReversalRedMaxService",
	"ReversalRedService", "RevolveService", "RikaDownslamService", "RikaGrabService",
	"RikaHaymakerService", "RikaLaunchService", "RikaLoveBeamService", "RikaService",
	"RikaSlamService", "RikaSmashService", "RikaThrowService", "RisingRageService",
	"RoachSwarmService", "RoadRageService", "RootRampageService", "RootSurfService",
	"RootSwarmService", "RoughEnergyService", "RouletteService", "RuptureService",
	"RushService", "RyuService", "SacrilegiousService", "SeaOfBranchesService",
	"SecondHelpingService", "SecondWindService", "SelfPerfectionService", "SettingsService",
	"SeveranceKickService", "SeveringPathService", "ShadowSwarmService", "SharpenService",
	"ShopService", "ShutUpService", "ShutterDoorService", "SkyDistortionService",
	"SlicingExorcismService", "SoulfireService", "SpeedCrashService", "SpikeWrathService",
	"StabilizeService", "StaffExtendService", "StaffUppercutService", "StockpileService",
	"SuperTzeService", "SupernovaService", "SurgingThornsService", "SwiftKickService",
	"TechniqueChargeService", "TelemetryService", "TendrilGrabService", "ThinIceBreakerService",
	"ThirdWheelService", "ThisDessertService", "TimeCellMoonPalaceService", "ToadService",
	"TodoService", "TojiService", "TopSpeedService", "TranscendService",
	"TripService", "TripleSentenceService", "TurbulanceService", "TwofoldKickService",
	"UltraCannon2Service", "UltraCannonService", "UltraSpinService", "UnsatisfiedService",
	"UroService", "VRService", "VeilstepService", "VerdictService",
	"WerentInvitedService", "WhatAreYouAfterService", "WhiplashService", "WideSPStrikesService",
	"WingKingService", "WingThrowService", "WorkshopService", "YukiService",
	"YutaService",
}

-- общие события, которые встречаются у сервисов (RE.<имя>)
Services.EVENTS = {
	"AcceptRules", "Action", "Activated", "Activated2",
	"Awaken", "BuildEvent", "BuildExperiencePlaytestTeleport", "Buy",
	"CFix", "CanChatWith", "Change", "ChangeInv",
	"ChangeMVP", "ChangeSkin", "Chase", "Chat",
	"CmdrEvent", "Code", "Create", "CreateOrJoinParty",
	"CustomUpload", "Daily", "Dash", "DataLoad",
	"DataQuery", "Deactivated", "Debree", "Debug",
	"Delete", "Destroy", "Donate", "Drop",
	"DropkickHitbox", "Effects", "EjectHitbox", "Emote",
	"EmoteEnd", "Equip", "Event", "ExpChatFeatureValueChanged",
	"FX", "Favourite", "Filter", "ForceFun",
	"Give", "Hitbox", "IntegrityCheckProcessorKey2_AutomaticAssetCaptureSender_LocalizationService", "IntegrityCheckProcessorKey2_DynamicTranslationSender_LocalizationService",
	"IntegrityCheckProcessorKey2_LocalizationTableAnalyticsSender_LocalizationService", "IntegrityCheckProcessorKey2_TextSafetyAnalyticsSender_LocalizationService", "JumpRequest", "LOOK",
	"Load", "LoadPack", "Loaded", "M1",
	"M2", "MatchEnd", "Melee", "Message",
	"MobileLayout", "ModerateChatSettingUpdated", "MoveAway", "MoveIn",
	"NewPlayerCanManageDetails", "NewPlayerGroupDetails", "Notification", "OpenShop",
	"PARTICLE", "Packs", "PlatformLeaderboardPush", "PlatformLeaderboardTabClosed",
	"PlatformLeaderboardTabOpened", "Playlist", "Preview", "Purchase",
	"ReferredPlayerJoin", "RemoteEvent", "Report", "Request",
	"RequestDeviceCameraOrientationCapability", "RequestPlayerProfileSettings", "Reset", "ResetDash",
	"Respawn", "RightActivated", "RightDeactivated", "SFX",
	"SendPlayerBlockList", "SendPlayerProfileSettings", "SendRobux", "ServerSideBulkPurchaseEvent",
	"SetDialogInUse", "SetPlayerBlockList", "SetUserActive", "Setting",
	"ShowFriendJoinedPlayerToast", "ShowPlayerJoinedFriendsToast", "SlotName", "Special",
	"Spectate", "Talk", "Teleport", "TeleportToPurchasedVIPServer",
	"Throwable", "Ultimate", "UltimateEnchain", "Unban",
	"Update", "UpdateLocalPlayerBlockList", "UpdateLog", "UpdateOdds",
	"UpdatePlayerBlockList", "UpdatePlayerProfileSettings", "Upload", "Votekick",
	"Vows", "Weekly",
}

-- сервисы, которые точно есть на клиенте и нужны бою
Services.CORE = {
	MovesetService = true,
	MovementService = true,
	BlockService = true,
	HitboxService = true,
	DomainService = true,
	CustomService = true,
	ItemService = true,
	AntiCheatService = true,
	RagdollService = true,
}

local index = nil

local function normalize(text)
	if type(text) ~= "string" then
		return ""
	end
	return (string.lower(text):gsub("[^%w]", ""))
end

function Services.Index()
	if index then
		return index
	end
	index = {}
	for _, name in ipairs(Services.LIST) do
		index[normalize(name)] = name
	end
	return index
end

-- "Severing Path" -> "SeveringPathService", "Outburst" -> "OutburstService"
function Services.Match(text)
	local key = normalize(text)
	if key == "" then
		return nil
	end
	local map = Services.Index()
	if map[key .. "service"] then
		return map[key .. "service"]
	end
	if map[key] then
		return map[key]
	end
	-- частичное совпадение: имя скилла в игре короче имени сервиса
	local best, bestLength = nil, 0
	for normalized, name in pairs(map) do
		if #normalized >= 6 and (normalized:find(key, 1, true) == 1 or key:find(normalized, 1, true) == 1) then
			if #normalized > bestLength then
				best, bestLength = name, #normalized
			end
		end
	end
	return best
end

function Services.IsKnown(name)
	if type(name) ~= "string" then
		return false
	end
	return Services.Index()[normalize(name)] ~= nil
end

-- все сервисы, чьё имя начинается с префикса персонажа (Rika* -> Рика)
function Services.StartingWith(prefix)
	local out = {}
	local key = normalize(prefix)
	if key == "" then
		return out
	end
	for _, name in ipairs(Services.LIST) do
		if normalize(name):find(key, 1, true) == 1 then
			out[#out + 1] = name
		end
	end
	return out
end

function Services.Count()
	return #Services.LIST
end

return Services
