AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")

include("shared.lua")

local size = 8
function ENT:Initialize()
    self:SetModel("models/spiderweb/spiderweb.mdl")

    self:SetCollisionGroup(COLLISION_GROUP_WORLD)
    self:PhysicsInit(SOLID_BBOX)
    self:SetSolid(SOLID_BBOX)
    self:SetMoveType(MOVETYPE_NONE)
    self:DrawShadow(false)
    self:SetTrigger(true)

    self:SetModelScale(size*5, 1)
    self:SetCollisionBounds(Vector(-size, -size, 1)/4, Vector(size, size, 1)/4)

    self:SetHealth(0)
    self:SetMaxHealth(40)
end

function ENT:Use(activator, caller)
end

-- Puxa a vítima para o centro sem atravessar parede nem prop.
local function SnapToWeb(web, ply)
    local from = ply:GetPos()
    local webPos = web:GetPos()
    local tr = util.TraceEntity({
        start = from,
        endpos = Vector(webPos.x, webPos.y, from.z),
        filter = { ply, web },
        mask = MASK_PLAYERSOLID,
    }, ply)

    if !tr.StartSolid then ply:SetPos(tr.HitPos) end
end

function ENT:BitePlayer(ply)
    local owner = self:GetOwner()

    local applied = SlashModules.ApplyTargetEffect(ply, owner, {
        name = "Web Trapped",
        time = 999,
        trapEnt = self,
    })
    if applied == false then return false end

    self.Victim = ply
    self.VictimTeam = ply:Team()
    ply.spiderWeb = self

    SnapToWeb(self, ply)

    if SherlockHNS then
        ply:SetNWEntity("blast_web_trap", self)
    else
        ply:TakeDamage(10, owner)
    end

    ply:EmitSound("physics/flesh/flesh_squishy_impact_hard1.wav", 125)

    if IsValid(owner) then
        SlashModules.PillAbility(owner, "Boost")
    end

    return true
end

-- Solta a vítima. Pode ser chamado mais de uma vez.
function ENT:Release()
    local ply = self.Victim
    self.Victim = nil
    if !IsValid(ply) or ply.spiderWeb != self then return end

    ply.spiderWeb = nil
    if ply:GetNWEntity("blast_web_trap") == self then
        ply:SetNWEntity("blast_web_trap", NULL)
    end
    if ply:HasEffect("Web Trapped") then ply:TakeEffect("Web Trapped", 999) end
end

function ENT:OnRemove()
    self:Release()
end

function ENT:StartTouch(ent)
    if self.TOUCHED or !IsValid(ent) or !ent:IsPlayer() then return end
    if IsValid(ent.pk_pill_ent) or ent:HasEffect("Web Trapped") then return end

    if SherlockHNS and (not IsValid(self:GetOwner()) or not SherlockHNS.CanTarget(ent, self:GetOwner())) then return end

    self.TOUCHED = true
    if !self:BitePlayer(ent) then self.TOUCHED = nil end
end

function ENT:Think()
    -- A aranha morreu, saiu ou trocou de pill.
    if self.OwnerPill != nil and !IsValid(self.OwnerPill) then
        self:Remove()
        return
    end

    if self.TOUCHED then
        -- Vítima saiu, morreu, mudou de time (infecção) ou perdeu o efeito:
        -- sem isto a teia usada ficava no mapa ocupando uma das vagas.
        local ply = self.Victim
        if !IsValid(ply) or !ply:Alive() or ply:Team() != self.VictimTeam or !ply:HasEffect("Web Trapped") then
            self:Remove()
            return
        end
    elseif SherlockHNS then
        local mins, maxs = self:WorldSpaceAABB()
        for _, target in ipairs(ents.FindInBox(mins, maxs)) do
            self:StartTouch(target)
            if self.TOUCHED then break end
        end
    end

    self:NextThink(CurTime() + 0.1)
    return true
end

-- Um único hook para todas as teias.
hook.Add("KeyPress", "HuntsmanSpider_WebEscape", function(ply, key)
    if key != IN_JUMP then return end

    local web = ply.spiderWeb
    if !IsValid(web) or web.Victim != ply then return end

    web:SetHealth(web:Health() + 1)

    if web:Health() >= web:GetMaxHealth() then
        web:Release()
        web:Remove()
    end
end)
