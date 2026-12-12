if SERVER then
    AddCSLuaFile()
end

sound.Add({ 
	name = "spider.step", 
	channel = CHAN_STATIC, 
	volume = 1, 
	level = 80,
	pitch = 100,
	sound = {
		"spiderstep1.wav",
		"spiderstep2.wav",
		"spiderstep3.wav",
		"spiderstep4.wav",
		"spiderstep5.wav",
		"spiderstep6.wav",
	}
})

local MAX_WEBS = 3          -- por aranha
local BITE_RANGE = 200
local CAMO_RANGE = 750      -- o pulo percorre ~700u em 1s; acima disso não gruda
local CAMO_COLOR = Color(255, 255, 255, 35)

-- Teto e chão ignoram players, a própria aranha e outras teias.
local function traceSurface(ply, pill, start, offset)
    local puppet = pill:GetPuppet()
    return util.TraceLine({
        start = start,
        endpos = start + offset,
        filter = function(ent)
            return not (ent == pill or ent == puppet or ent:IsPlayer() or ent:GetClass() == "webtrap")
        end,
    })
end

local function placeWeb(ply, pill)
    local tr = traceSurface(ply, pill, ply:GetPos() + Vector(0, 0, 4), Vector(0, 0, -10000))
    if !tr.Hit or tr.HitSky or tr.StartSolid then return false end

    local trap = ents.Create("webtrap")
    if !IsValid(trap) then return false end

    local ang = tr.HitNormal:Angle()
    ang.p = ang.p + 90

    trap:SetModelScale(.01)
    trap:SetPos(tr.HitPos)
    trap:SetAngles(ang)
    trap:SetOwner(ply)
    trap.OwnerPill = pill -- a teia some junto com a pill
    trap:Spawn()

    -- Lista em ordem de criação: a que sai é sempre a mais antiga desta aranha.
    local webs = {}
    for _, web in ipairs(pill.spiderWebs or {}) do
        if IsValid(web) then webs[#webs + 1] = web end
    end
    webs[#webs + 1] = trap
    while #webs > MAX_WEBS do table.remove(webs, 1):Remove() end
    pill.spiderWebs = webs

    pill:EmitSound("npc/headcrab_poison/ph_hiss1.wav", 125)
end

local function attachCamo(ply, pill, hitPos)
    local puppet = pill:GetPuppet()
    if !IsValid(puppet) then return end

    pill.spiderCamo = {
        view = ply:GetViewOffset(),
        viewDucked = ply:GetViewOffsetDucked(),
        color = puppet:GetColor(),
        renderMode = puppet:GetRenderMode(),
    }

    ply:SetLocalVelocity(vector_origin)
    ply:SetPos(hitPos - Vector(0, 0, 60))
    ply:SetMoveType(MOVETYPE_NONE)
    ply:SetViewOffset(pill.spiderCamo.view - Vector(0, 0, 100))
    ply:SetViewOffsetDucked(pill.spiderCamo.view - Vector(0, 0, 100))

    -- Transparência feita no servidor: replica para todos, inclusive quem entrar depois.
    puppet:SetRenderMode(RENDERMODE_TRANSALPHA)
    puppet:SetColor(CAMO_COLOR)
    puppet:DrawShadow(false)

    ply:HangEffect({
        name = "Spider Camo",
        time = 999,
    })
end

local function detachCamo(ply, pill)
    local state = pill.spiderCamo
    pill.spiderCamo = nil

    local puppet = pill:GetPuppet()
    if IsValid(puppet) then
        puppet:SetRenderMode(state.renderMode)
        puppet:SetColor(state.color)
        puppet:DrawShadow(true)
    end

    ply:SetMoveType(MOVETYPE_WALK)
    ply:SetViewOffset(state.view)
    ply:SetViewOffsetDucked(state.viewDucked)
    ply:TakeEffect("Spider Camo", 1)
end

local function toggleCamo(ply, pill)
    local timerName = "HuntsmanSpider_Camo_" .. pill:EntIndex()

    if pill.spiderCamo then
        timer.Remove(timerName)
        detachCamo(ply, pill)
        return
    end

    local ceiling = traceSurface(ply, pill, ply:GetPos(), Vector(0, 0, CAMO_RANGE))
    if !ceiling.Hit or ceiling.HitSky then return false end

    ply:SetVelocity(Vector(0, 0, 1000))

    local function tryAttach()
        if !IsValid(ply) or !IsValid(pill) or !ply:Alive() or ply.pk_pill_ent != pill then
            timer.Remove(timerName)
            return
        end

        local tr = traceSurface(ply, pill, ply:GetPos(), Vector(0, 0, 75))
        if !tr.Hit or tr.HitSky then return end

        timer.Remove(timerName)
        attachCamo(ply, pill, tr.HitPos)
    end

    timer.Create(timerName, 0.1, 10, tryAttach)
    tryAttach()

    return 1
end

local function wallBetween(from, to)
    return util.TraceLine({ start = from, endpos = to, mask = MASK_SOLID_BRUSHONLY }).Hit
end

-- A aranha é baixa (hull de 32): um único ponto 50 unidades acima do chão fica
-- dentro do teto em dutos e vãos, e aí nenhuma mordida acertava. Basta uma
-- linha livre entre o corpo da aranha e o corpo da vítima.
local function biteReaches(ply, target)
    local base = ply:GetPos()
    local body = base + Vector(0, 0, 8)
    local goals = { target:WorldSpaceCenter(), target:EyePos() }

    for _, height in ipairs({ 8, 24, 50 }) do
        local start = base + Vector(0, 0, height)
        -- Só usa um ponto alto alcançável do corpo: nunca morde através do teto.
        if height == 8 or not wallBetween(body, start) then
            for _, goal in ipairs(goals) do
                if not wallBetween(start, goal) then return true end
            end
        end
    end

    return false
end

-- Mordida no Sherlock HnS: a Kill API escolhe o alvo (vivo, elegível, o mais
-- próximo) e aqui só exigimos que não exista parede no caminho.
local function hnsBite(ply, pill)
    local center = ply:GetPos() + Vector(0, 0, 50)
    local victim = SherlockHNS.FindVictim(ply, center, BITE_RANGE, {
        filter = function(target) return biteReaches(ply, target) end,
    })

    -- Errou: retorna nil para o cooldown de ataque do killer continuar valendo.
    if !victim then return end

    local started = pk_pills.playHNSJumpscare(ply, pill, victim, 0.5, {
        animation = "jumpscare", camera = "PILLSJUMPCAM", offset = 100,
    })
    if !started then return false end

    timer.Simple(0.25, function()
        if !IsValid(pill) or !IsValid(victim) or !victim:Alive() then return end
        pill:EmitSound("spiderbite2.wav")
        SlashModules.BloodEffect(victim, true)
    end)
end

pk_pills.packStart("Huntsman Spider", "AnalogHorrorPills_blastnit_spider", "pills/pill_blast_sider.png")
pk_pills.register('pill_blast_sider', {
    printName = 'Huntsman Spider',  
    hnsHitbox = {}, -- Hitbox API: caixa = hull da pill (tiros redirecionados)
    model = "models/blastnit/Husntamn/JackieSpider.mdl",
    modelScale = 0.7,

    hull = Vector(32, 32, 32),

    abilities = {
        {
            name = "Night Vision",
            key = KEY_F,
            hnsKeyLabel = "F",
            hnsIcon = "night_vision.png",
            cooldown = 1,
            mat = Material("night_vision.png", "smooth"),
            func = function(ply, pill) end -- Client Stuff
        },
        {
            name = "Web Trap",
            key = KEY_E,
            hnsKeyLabel = "E",
            hnsIcon = "pill_blast_sider/trap.png",
            cooldown = 10,
            mat = Material("pill_blast_sider/trap.png", "smooth"),
            func = placeWeb
        },
        {
            name = "Camo",
            key = KEY_R,
            hnsKeyLabel = "R",
            hnsIcon = "pill_blast_sider/camo.png",
            cooldown = 10,
            mat = Material("pill_blast_sider/camo.png", "smooth"),
            func = toggleCamo
        },
        {
            name = "Boost",
            key = "PASSIVE",
            hnsKeyLabel = "PASSIVA",
            hnsIcon = "pill_blast_sider/boost.png",
            cooldown = 10,
            mat = Material("pill_blast_sider/boost.png", "smooth"),
            func = function(ply, pill)
                ply:HangEffect({
                    name = "Spider Boost",
                    time = 10,
                })

                pill:EmitSound("npc/headcrab_poison/ph_talk"..math.random(3)..".wav", 125)
            end
        },
    },

    noragdoll = true,
    anims = {
        default = {
            idle = "idle",
            jumpscare = "kill",
            walk = "walk",
            run = "run",
            crouch_walk = "sneak",
        },
    },
    moveSpeed = {
        walk = 200,
        run = 600,
        ducked = 20,
    },
    sounds = {
		step = 'spider.step',
    },
    type = 'ply',
    camera = {
        offset = Vector(0, 0, 50),
        dist = 200,
    },
    jumpPower = 0,
    health = 2000,
    movePoseMode = "xy",
    aim = {
        xPose ="aim_yaw",
        yPose = "aim_pitch",
        nocrosshair = true
    },   
    canAim = function(ply,ent) return ent.active end,    
    attack = {
        mode = 'trigger',
        func = function(ply, ent)
            return SlashModules.Jumpscare(ply)
        end
    },
    attack2 = {
        mode = "trigger",
        func = function(ply, ent)
        end,
    },
    reload = function(ply,ent)
    end,
    flashlight = function(ply, ent)
    end,
    jump = function(ply, ent) end,
}, function(form)
    -- The legacy damage branches are for Sandbox and NPCs.
    form.hnsKillAPI = true
    form.hnsAbilities = {
        { id = "attack", name = "Ataque", key = IN_ATTACK, OnUse = hnsBite },
    }
    form.attack, form.attack2, form.reload = nil, nil, nil
    SlashModules.ConfigureHNSAbilities(form)
end)