local ffi = require "ffi"
local buffer = require "string.buffer"
local assert, getmetatable, pairs, select, type = assert, getmetatable, pairs, select, type
local ffi_istype = ffi.istype
local string_byte = string.byte

ffi.cdef [[
typedef struct GRBbatch GRBbatch;
typedef struct GRBmodel GRBmodel;
typedef struct GRBenv GRBenv;
int GRBgetattrinfo(GRBmodel *, const char *, int *, int *, int *);
int GRBgetintattr(GRBmodel *, const char *, int *);
int GRBsetintattr(GRBmodel *, const char *, int);
int GRBgetintattrelement(GRBmodel *, const char *, int, int *);
int GRBsetintattrlist(GRBmodel *, const char *, int, int *, int *);
int GRBgetdblattr(GRBmodel *, const char *, double *);
int GRBgetdblattrelement(GRBmodel *, const char *, int, double *);
int GRBgetdblattrarray(GRBmodel *, const char *, int, int, double *);
int GRBgetdblattrlist(GRBmodel *, const char *, int, int *, double *);
int GRBsetdblattrlist(GRBmodel *, const char *, int, int *, double *);
int GRBoptimize(GRBmodel *);
int GRBreadmodel(GRBenv *, const char *, GRBmodel **);
int GRBread(GRBmodel *, const char *);
int GRBwrite(GRBmodel *, const char *);
int GRBnewmodel(GRBenv *, GRBmodel **, const char *, int, double *, double *, double *, char *, char **);
int GRBaddvar(GRBmodel *, int, int *, double *, double, double, double, char, const char *);
int GRBXaddvars(GRBmodel *, int, size_t, size_t *, int *, double *, double *, double *, double *, char *, char **);
int GRBaddconstr(GRBmodel *, int, int *, double *, char, double, const char *);
int GRBdelvars(GRBmodel *, int, int *);
int GRBdelconstrs(GRBmodel *, int, int *);
int GRBupdatemodel(GRBmodel *);
int GRBfreemodel(GRBmodel *);
int GRBcomputeIIS(GRBmodel *);
int GRBgetintparam(GRBenv *, const char *, int *);
int GRBsetintparam(GRBenv *, const char *, int);
int GRBgetparamtype(GRBenv *, const char *);
int GRBloadenvinternal(GRBenv **, const char *, int, int, int);
GRBenv *GRBgetenv(GRBmodel *);
void GRBfreeenv(GRBenv *);
const char *GRBgeterrormsg(GRBenv *);
void GRBversion(int *, int *, int *);
]]

local C = pcall(function() return ffi.C.GRBversion end) and ffi.C
	or ffi.load(os.getenv("LIBGUROBI") or "gurobi120")

---- Auxiliary -----------------------------------------------------------------

local function vec_reset(vec)
	vec.n = 0
	return vec
end

local function vec_realloc(vec, newcap)
	local newi = ffi.new("int[?]", newcap)
	local newv = ffi.new(vec.t, newcap)
	if vec.n > 0 then
		ffi.copy(newi, vec.i, vec.n*ffi.sizeof("int"))
		ffi.copy(newv, vec.v, ffi.sizeof(vec.t, vec.n))
	end
	vec.i = newi
	vec.v = newv
	vec.cap = newcap
end

local function vec_set(vec, i, v)
	if v == 0 then return vec end
	local idx = vec.n
	if idx >= vec.cap then
		vec_realloc(vec, vec.cap == 0 and 8 or vec.cap*2)
	end
	if type(i) == "table" then
		i = assert(i.index, "index must be a row or column")
	end
	vec.n = idx+1
	vec.i[idx] = i
	vec.v[idx] = v
	return vec
end

local function vec_settab(vec, tab)
	for k,v in pairs(tab) do
		vec_set(vec, k, v)
	end
	return vec
end

local function vec__tostring(vec)
	local buf = buffer.new()
	buf:put("[")
	for i=0, vec.n-1 do
		buf:putf(" %d:%g", vec.i[i], vec.v[i])
	end
	buf:put(" ]")
	return tostring(buf)
end

local vec_mt = {
	reset      = vec_reset,
	set        = vec_set,
	settab     = vec_settab,
	__tostring = vec__tostring
}
vec_mt.__index = vec_mt

local function isvec(x)
	return getmetatable(x) == vec_mt
end

local doublearray_ct = ffi.typeof("double[?]")
local function vec(t)
	return setmetatable({
		i   = nil,
		v   = nil,
		n   = 0,
		cap = 0,
		t   = t and ffi.typeof("$[?]", ffi.typeof(t)) or doublearray_ct
	}, vec_mt)
end

local tmp_int = ffi.new("int[3]")
local tmp_double = ffi.new("double[1]")

---- Constants -----------------------------------------------------------------

local GRB_LOADED          =  1
local GRB_OPTIMAL         =  2
local GRB_INFEASIBLE      =  3
local GRB_INF_OR_UNBD     =  4
local GRB_UNBOUNDED       =  5
local GRB_CUTOFF          =  6
local GRB_ITERATION_LIMIT =  7
local GRB_NODE_LIMIT      =  8
local GRB_TIME_LIMIT      =  9
local GRB_SOLUTION_LIMIT  = 10
local GRB_INTERRUPTED     = 11
local GRB_NUMERIC         = 12
local GRB_SUBOPTIMAL      = 13
local GRB_INPROGRESS      = 14
local GRB_USER_OBJ_LIMIT  = 15
local GRB_WORK_LIMIT      = 16
local GRB_MEM_LIMIT       = 17

local MODEL_STATUS = {
	[GRB_LOADED]          = "loaded",
	[GRB_OPTIMAL]         = "optimal",
	[GRB_INFEASIBLE]      = "infeasible",
	[GRB_INF_OR_UNBD]     = "inf_or_unbd",
	[GRB_UNBOUNDED]       = "unbounded",
	[GRB_CUTOFF]          = "cutoff",
	[GRB_ITERATION_LIMIT] = "iteration_limit",
	[GRB_NODE_LIMIT]      = "node_limit",
	[GRB_TIME_LIMIT]      = "time_limit",
	[GRB_SOLUTION_LIMIT]  = "solution_limit",
	[GRB_INTERRUPTED]     = "interrupted",
	[GRB_NUMERIC]         = "numeric",
	[GRB_SUBOPTIMAL]      = "suboptimal",
	[GRB_INPROGRESS]      = "inprogress",
	[GRB_USER_OBJ_LIMIT]  = "user_obj_limit",
	[GRB_WORK_LIMIT]      = "work_limit",
	[GRB_MEM_LIMIT]       = "mem_limit"
}

local GRB_BASIC           =  0
local GRB_NONBASIC_LOWER  = -1
local GRB_NONBASIC_UPPER  = -2
local GRB_SUPERBASIC      = -3

local GRB_INFINITY        = 1e100

local GRB_CONTINUOUS      = string.byte 'C'
local GRB_BINARY          = string.byte 'B'
local GRB_INTEGER         = string.byte 'I'
local GRB_SEMICONT        = string.byte 'S'
local GRB_SEMIINT         = string.byte 'N'

local GRB_LESS_EQUAL      = string.byte '<'
local GRB_GREATER_EQUAL   = string.byte '>'
local GRB_EQUAL           = string.byte '='

local CHAR   = 0
local INT    = 1
local DOUBLE = 2
local STRING = 3

local ATTR_MODEL  = 0
local ATTR_VAR    = 1
local ATTR_LINCST = 2
local ATTR_SOS    = 3
local ATTR_QCST   = 4
local ATTR_GENCST = 5

local function tochar(c)
	if type(c) == "string" then
		c = string_byte(c)
	end
	return c
end

---- Error handling ------------------------------------------------------------
-- https://docs.gurobi.com/projects/optimizer/en/current/reference/numericcodes/errors.html#tableerrorcodes

local OUT_OF_MEMORY = 10001
local NULL_ARGUMENT = 10002
local INVALID_ARGUMENT = 10003
local UNKNOWN_ATTRIBUTE = 10004
local DATA_NOT_AVAILABLE = 10005
local INDEX_OUT_OF_RANGE = 10006
local UNKNOWN_PARAMETER = 10007
local VALUE_OUT_OF_RANGE = 10008
local NO_LICENSE = 10009
local SIZE_LIMIT_EXCEEDED = 10010
local CALLBACK = 10011
local FILE_READ = 10012
local FILE_WRITE = 10013
local NUMERIC = 10014
local IIS_NOT_INFEASIBLE = 10015
local NOT_FOR_MIP = 10016
local OPTIMIZATION_IN_PROGRESS = 10017
local DUPLICATES = 10018
local NODEFILE = 10019
local Q_NOT_PSD = 10020
local QCP_EQUALITY_CONSTRAINT = 10021
local NETWORK = 10022
local JOB_REJECTED = 10023
local NOT_SUPPORTED = 10024
local EXCEED_2B_NONZEROS = 10025
local INVALID_PIECEWISE_OBJ = 10026
local UPDATEMODE_CHANGE = 10027
local CLOUD = 10028
local MODEL_MODIFICATION = 10029
local CSWORKER = 10030
local TUNE_MODEL_TYPES = 10031
local SECURITY = 10032
local NOT_IN_MODEL = 20001
local FAILED_TO_CREATE_MODEL = 20002
local INTERNAL = 20003

local ERROR_MESSAGES = {
	[OUT_OF_MEMORY] = "Available memory was exhausted",
	[NULL_ARGUMENT] = "NULL input value provided for a required argument",
	[INVALID_ARGUMENT] = "An invalid value was provided for a routine argument",
	[UNKNOWN_ATTRIBUTE] = "Tried to query or set an unknown attribute",
	[DATA_NOT_AVAILABLE] = "Attempted to query or set an attribute that could not be accessed at that time",
	[INDEX_OUT_OF_RANGE] = "Tried to query or set an attribute, but one or more of the provided indices (e.g., constraint index, variable index) was outside the range of valid values",
	[UNKNOWN_PARAMETER] = "Tried to query or set an unknown parameter",
	[VALUE_OUT_OF_RANGE] = "Tried to set a parameter to a value that is outside the parameter’s valid range",
	[NO_LICENSE] = "Failed to obtain a valid license",
	[SIZE_LIMIT_EXCEEDED] = "Attempted to solve a model that is larger than the limit for a demo license",
	[CALLBACK] = "Problem in callback",
	[FILE_READ] = "Failed to read the requested file",
	[FILE_WRITE] = "Failed to write the requested file",
	[NUMERIC] = "Numerical error during requested operation",
	[IIS_NOT_INFEASIBLE] = "Attempted to perform infeasibility analysis on a feasible model",
	[NOT_FOR_MIP] = "Requested operation not valid for a MIP model",
	[OPTIMIZATION_IN_PROGRESS] = "Tried to query or modify a model while optimization was in progress",
	[DUPLICATES] = "Constraint, variable, or SOS contained duplicated indices",
	[NODEFILE] = "Error in reading or writing a node file during MIP optimization",
	[Q_NOT_PSD] = "Q matrix in QP model is not positive semi-definite",
	[QCP_EQUALITY_CONSTRAINT] = "QCP equality constraint specified (only inequalities are supported if the NonConvex parameter is set to 0 or 1)",
	[NETWORK] = "Problem communicating with the Gurobi Compute Server",
	[JOB_REJECTED] = "Gurobi Compute Server responded, but was unable to process the job (typically because the queuing time exceeded the user-specified timeout or because the queue has exceeded its maximum capacity)",
	[NOT_SUPPORTED] = "Feature not supported",
	[EXCEED_2B_NONZEROS] = "Exceeded 2 billion nonzeros",
	[INVALID_PIECEWISE_OBJ] = "Piecewise-linear objective property violated",
	[UPDATEMODE_CHANGE] = "The UpdateMode parameter can not be modified once a model has been created.",
	[CLOUD] = "Problems launching a Gurobi Instant Cloud job.",
	[MODEL_MODIFICATION] = "Invalid model",
	[CSWORKER] = "Application problem",
	[TUNE_MODEL_TYPES] = "Bad model types for tuning",
	[SECURITY] = "Security error",
	[NOT_IN_MODEL] = "Tried to use a constraint or variable that is not in the model, either because it was removed or because it has not yet been added.",
	[FAILED_TO_CREATE_MODEL] = "Failed to create the requested model",
	[INTERNAL] = "Internal Gurobi error"
}

local function throw(err, level)
	if type(err) == "number" then
		err = ERROR_MESSAGES[err]
	end
	error(err, (level or 1)+1)
end

local function check(env, err)
	if err ~= 0 then
		if env then
			if type(env) == "table" then
				env = env.raw
			end
			if ffi.istype("GRBmodel *", env) then
				env = C.GRBgetenv(env)
			end
			local msg = C.GRBgeterrormsg(env)
			if msg then msg = err end
		end
		throw(err, 2)
	end
end

---- GRBenv --------------------------------------------------------------------

local function version()
	C.GRBversion(tmp_int+0, tmp_int+1, tmp_int+2)
	return tmp_int[0], tmp_int[1], tmp_int[2]
end

local function loadenv(logfile)
	local envp = ffi.new("GRBenv *[1]")
	check(nil, C.GRBloadenvinternal(envp, logfile, version()))
	return envp[0]
end

local function env_readmodel(env, filename)
	local modelp = ffi.new("GRBmodel *[1]")
	check(env, C.GRBreadmodel(env, filename, modelp))
	return modelp[0]
end

local function env_newmodel(env, name)
	local modelp = ffi.new("GRBmodel *[1]")
	check(env, C.GRBnewmodel(env, modelp, name, 0, nil, nil, nil, nil, nil))
	return modelp[0]
end

local function env_getintparam(env, name)
	check(env, C.GRBgetintparam(env, name, tmp_int))
	return tmp_int[0]
end

local function env_setintparam(env, name, value)
	check(env, C.GRBsetintparam(env, name, value))
end

local function env_setparam(env, name, value)
	local ty = type(value)
	if ty == "number" then
		local pty = C.GRBgetparamtype(env, name)
		if pty == INT then
			env_setintparam(env, name, value)
		end
	end
end

local function env_free(env)
	ffi.gc(env, nil)
	C.GRBfreeenv(env)
end

---- GRBmodel ------------------------------------------------------------------

local function grbmodel_getintattr(model, name)
	check(model, C.GRBgetintattr(model, name, tmp_int))
	return tmp_int[0]
end

local function grbmodel_getintattrelement(model, name, element)
	check(model, C.GRBgetintattrelement(model, name, element, tmp_int))
	return tmp_int[0]
end

local function grbmodel_getdblattr(model, name)
	check(model, C.GRBgetdblattr(model, name, tmp_double))
	return tmp_double[0]
end

local function grbmodel_getdblattrelement(model, name, element)
	check(model, C.GRBgetdblattrelement(model, name, element, tmp_double))
	return tmp_double[0]
end

local function grbmodel_attrinfo(model, name)
	check(model, C.GRBgetattrinfo(model, name, tmp_int+0, tmp_int+1, tmp_int+2))
	return tmp_int[0], tmp_int[1], tmp_int[2] ~= 0
end

-- model_getattr(model, name)                     ->  get model attribute
-- model_getattr(model, name, idx)                ->  get attribute element
-- model_getattr(model, name, array, idxs, num)   ->  get attribute list
-- model_getattr(model, name, array, start, len)  ->  get attribute array
local function grbmodel_getattr(model, name, dest, start, len)
	local dtype = grbmodel_attrinfo(model, name)
	if dest == nil then
		if dtype == INT then
			return grbmodel_getintattr(model, name)
		elseif dtype == DOUBLE then
			return grbmodel_getdblattr(model, name)
		end
	elseif type(dest) == "number" then
		if dtype == INT then
			return grbmodel_getintattrelement(model, name, dest)
		elseif dtype == DOUBLE then
			return grbmodel_getdblattrelement(model, name, dest)
		end
	elseif type(start) == "number" then
		if dtype == DOUBLE then
			check(model, C.GRBgetdblattrarray(model, name, start, len, dest))
		end
	else
		if dtype == DOUBLE then
			check(model, C.GRBgetdblattrlist(model, name, len, start, dest))
		end
	end
end

local function grbmodel_setintattr(model, name, value)
	check(model, C.GRBsetintattr(model, name, value))
end

local function grbmodel_setintattrlist(model, name, value)
	check(model, C.GRBsetintattrlist(model, name, value.n, value.i, value.v))
end

local function grbmodel_setdblattrlist(model, name, value)
	check(model, C.GRBsetdblattrlist(model, name, value.n, value.i, value.v))
end

-- model_setattr(model, name, scalar)             ->  set model attribute
-- model_setattr(model, name, vec)                ->  set list attribute
-- model_setattr(model, name, index, scalar)      ->  set element attribute
-- model_setattr(model, name, array, start, len)  ->  set array attribute
local function grbmodel_setattr(model, name, v1, v2, v3)
	if v3 then
		error("TODO: setxxxattrarray")
	elseif v2 then
		error("TODO: setxxxattrelement")
	elseif type(v1) == "number" then
		local dtype = grbmodel_attrinfo(model, name)
		if dtype == INT then
			grbmodel_setintattr(model, name, v1)
		end
	else
		if ffi_istype("double[?]", v1.v) then
			grbmodel_setdblattrlist(model, name, v1)
		elseif ffi_istype("int[?]", v1.v) then
			grbmodel_setintattrlist(model, name, v1)
		end
	end
end

local function grbmodel_free(model)
	check(nil, C.GRBfreemodel(model))
end

---- Variables and constraints -------------------------------------------------

local function notinmodel()
	throw(NOT_IN_MODEL)
end

local removed_mt = {
	get    = notinmodel,
	remove = notinmodel
}
removed_mt.__index = removed_mt

local function isremoved(x)
	return getmetatable(x) == removed_mt
end

local function varcon_remove(self)
	setmetatable(self, removed_mt)
end

local function varcon_getattr(self, name)
	return grbmodel_getattr(self.model.raw, name, self.index)
end

local var_mt = {
	get    = varcon_getattr,
	remove = varcon_remove
}
var_mt.__index = var_mt

local constr_mt = {
	get    = varcon_getattr,
	remove = varcon_remove
}
constr_mt.__index = constr_mt

---- Models --------------------------------------------------------------------

local function model_get(model, ...)
	return grbmodel_getattr(model.raw, ...)
end

local function model_set(model, name, value)
	grbmodel_setattr(model.raw, name, value)
end

local function model_status(model)
	return MODEL_STATUS[model_get(model, "Status")]
end

local function syncobjs(objs, num)
	local index = 0
	local delidx
	local delidxn = 0
	for i=0, num-1 do
		if isremoved(objs[i]) then
			if not delidx then delidx = {} end
			if objs[i].index then
				delidx[delidxn] = objs[i].index
				delidxn = delidxn+1
			end
		else
			objs[i].index = index
			index = index+1
		end
	end
	if delidx then
		index = 0
		for i=0, num-1 do
			if not isremoved(objs[i]) then
				objs[index] = objs[i]
				index = index+1
			end
		end
		while index<num do
			objs[index] = nil
			index = index+1
		end
		return delidxn, ffi.new("int[?]", delidxn, delidx)
	end
end

local function model_sync(model)
	local ndelvars, delvars = syncobjs(model.vars, model.nvar)
	if ndelvars then
		model.nvar = model.nvar - ndelvars
		check(model, C.GRBdelvars(model.raw, ndelvars, delvars))
	end
	local ndelconstr, delconstr = syncobjs(model.constrs, model.nconstr)
	if ndelconstr then
		model.nconstr = model.nconstr - ndelconstr
		check(model, C.GRBdelconstrs(model.raw, ndelconstr, delconstr))
	end
end

local function model_update(model)
	model_sync(model)
	check(model, C.GRBupdatemodel(model.raw))
end

local function model_optimize(model)
	model_sync(model)
	check(model, C.GRBoptimize(model.raw))
end

local function model_computeIIS(model)
	check(model, C.GRBcomputeIIS(model.raw))
end

local function model_read(model, filename)
	error("TODO") -- need to populate fields etc
	-- check(model, C.GRBread(model.raw, filename))
end

local function model_write(model, filename)
	model_sync(model)
	check(model, C.GRBwrite(model.raw, filename))
end

local function tovec(model, x)
	if not isvec(x) then
		local v = model.tmp_vec:reset()
		if x then
			v:settab(x)
		end
		return v
	else
		return x
	end
end

local function model_addvar(model, col, obj, lb, ub, vtype, name)
	col = tovec(model, col)
	check(model, C.GRBaddvar(model.raw, col.n, col.i, col.v, obj or 0, lb or 0, ub or GRB_INFINITY,
		tochar(vtype) or GRB_CONTINUOUS, name))
	local v = {model=model}
	if env_getintparam(model.env, "UpdateMode") ~= 0 then
		setmetatable(v, var_mt).index = model.nvar
	else
		setmetatable(v, removed_mt)
	end
	model.vars[model.nvar] = v
	model.nvar = model.nvar+1
	return v
end

local function model_newvar(model, info)
	return model_addvar(model, info.col, info.obj, info.lb, info.ub, info.vtype, info.name)
end

local function model_addconstr(model, row, sense, rhs, name)
	row = tovec(model, row)
	check(model, C.GRBaddconstr(model.raw, row.n, row.i, row.v, tochar(sense), rhs or 0, name))
	local c = {model=model}
	if env_getintparam(model.env, "UpdateMode") ~= 0 then
		setmetatable(c, constr_mt).index = model.nconstr
	else
		setmetatable(c, removed_mt)
	end
	model.constrs[model.nconstr] = c
	model.nconstr = model.nconstr+1
	return c
end

local function model_newconstr(model, info)
	return model_addconstr(model, info.row, info.sense, info.rhs, info.name)
end

local function model_remove(_, ...)
	local num = select("#", ...) == 1
	if num == 1 then
		-- allow the typical case `model_remove(model, obj)` to be jit compiled
		varcon_remove(...)
	else
		for i=1, num do
			varcon_remove(select(i, ...))
		end
	end
end

local function model_setobjective(model, obj, sense)
	if obj then
		grbmodel_setdblattrlist(model.raw, "Obj", tovec(model, obj))
	end
	if sense then
		if sense == "max" then sense = -1 end
		if sense == "min" then sense = 1 end
		grbmodel_setintattr(model.raw, "ModelSense", sense)
	end
end

local model_mt = {
	get          = model_get,
	set          = model_set,
	status       = model_status,
	update       = model_update,
	optimize     = model_optimize,
	computeIIS   = model_computeIIS,
	read         = model_read,
	write        = model_write,
	addvar       = model_addvar,
	newvar       = model_newvar,
	addconstr    = model_addconstr,
	newconstr    = model_newconstr,
	remove       = model_remove,
	setobjective = model_setobjective
}
model_mt.__index = model_mt

local function model(env, raw)
	return setmetatable({
		env     = env, -- hold reference to prevent env from being gc'd
		raw     = ffi.gc(raw, grbmodel_free),
		tmp_vec = vec(),
		vars    = {},
		constrs = {},
		nvar    = 0,
		nconstr = 0
	}, model_mt)
end

local function env_lreadmodel(env, filename)
	return model(env, env_readmodel(env, filename))
end

local function env_lnewmodel(env, name)
	return model(env, env_newmodel(env, name))
end

ffi.metatype(
	"GRBenv",
	{
		__index = {
			readmodel   = env_lreadmodel,
			newmodel    = env_lnewmodel,
			set         = env_setparam,
			free        = env_free
		},
		__gc = env_free
	}
)

--------------------------------------------------------------------------------

return {
	version             = version,
	loadenv             = loadenv,
	vec                 = vec,
}
