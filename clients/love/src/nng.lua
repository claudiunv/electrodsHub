-- LuaJIT FFI binding for the libnng transport used by the biomonitoring client.
local ffi = require("ffi")
local bit = require("bit")

ffi.cdef[[
void *dlopen(const char *, int);
]]
-- Hold an extra dlopen reference to libnng for the whole process lifetime.
-- LuaJIT unloads ffi.load libraries when the Lua state closes (or the library
-- object is collected); NNG background threads may still be running then,
-- and unmapping the library under them crashes at exit. This reference keeps
-- the library mapped; `nng.fini()` shuts the NNG threads down cleanly.
local _libnng_keepalive = ffi.C.dlopen("libnng.so", 0x00002) -- RTLD_NOW

local C = ffi.load("nng")

ffi.cdef[[
typedef struct nng_socket_s { uint32_t id; } nng_socket;

int nng_req0_open(nng_socket *);
int nng_sub0_open(nng_socket *);
int nng_listen(nng_socket, const char *, void *, int);
int nng_dial(nng_socket, const char *, void *, int);
int nng_send(nng_socket, const char *, size_t, int);
int nng_recv(nng_socket, void **, size_t *, int);
int nng_close(nng_socket);
int nng_socket_set_ms(nng_socket, const char *, int32_t);
int nng_socket_set_int(nng_socket, const char *, int);
int nng_sub0_socket_subscribe(nng_socket, const char *, size_t);
const char *nng_strerror(int);
void nng_free(void *, size_t);
void nng_fini(void);
]]

local M = {}

M.FLAG_ALLOC = 1
M.FLAG_NONBLOCK = 2

function M.error_text(rc)
  return ffi.string(C.nng_strerror(rc))
end

function M.open_req()
  local s = ffi.new("nng_socket")
  local rc = C.nng_req0_open(s)
  if rc ~= 0 then return nil, rc end
  return s
end

function M.open_sub()
  local s = ffi.new("nng_socket")
  local rc = C.nng_sub0_open(s)
  if rc ~= 0 then return nil, rc end
  return s
end

function M.listen(sock, url, flags)
  return C.nng_listen(sock, url, nil, flags or 0)
end

function M.dial(sock, url, flags)
  return C.nng_dial(sock, url, nil, flags or 0)
end

function M.set_ms(sock, name, ms)
  return C.nng_socket_set_ms(sock, name, ms)
end

function M.set_int(sock, name, value)
  return C.nng_socket_set_int(sock, name, value)
end

function M.subscribe(sock, prefix)
  prefix = prefix or ""
  return C.nng_sub0_socket_subscribe(sock, prefix, #prefix)
end

function M.send(sock, text)
  return C.nng_send(sock, text, #text, 0)
end

-- Receive one message. `flags` defaults to FLAG_ALLOC | FLAG_NONBLOCK.
-- Returns message string on success, or nil + nng error code.
local function recv_with_flags(sock, flags)
  local data_pp = ffi.new("void *[1]")
  local size_p = ffi.new("size_t[1]")
  local rc = C.nng_recv(sock, data_pp, size_p, flags)
  if rc ~= 0 then
    return nil, rc
  end
  local msg = ffi.string(data_pp[0], size_p[0])
  C.nng_free(data_pp[0], size_p[0])
  return msg
end

function M.recv_nonblock(sock)
  return recv_with_flags(sock, bit.bor(M.FLAG_ALLOC, M.FLAG_NONBLOCK))
end

function M.recv_blocking(sock)
  return recv_with_flags(sock, M.FLAG_ALLOC)
end

function M.close(sock)
  return C.nng_close(sock)
end

-- Stops NNG's background threads and frees NNG global resources. Call after all
-- sockets are closed and before the process exits; no NNG call may follow it.
function M.fini()
  C.nng_fini()
end

-- One req/rep round trip on a fresh socket.
-- Returns reply string on success, or nil + error text.
function M.request(url, text, send_timeout_ms, recv_timeout_ms)
  local sock, rc = M.open_req()
  if not sock then
    return nil, "cannot open req socket: " .. M.error_text(rc)
  end
  M.set_ms(sock, "send-timeout", send_timeout_ms or 300)
  M.set_ms(sock, "recv-timeout", recv_timeout_ms or 1500)
  M.set_ms(sock, "reconnect-time-min", 50)
  M.set_ms(sock, "reconnect-time-max", 250)
  rc = M.dial(sock, url, 0)
  if rc ~= 0 then
    M.close(sock)
    return nil, "cannot dial " .. url .. ": " .. M.error_text(rc)
  end
  rc = M.send(sock, text)
  if rc ~= 0 then
    M.close(sock)
    return nil, "cannot send request to " .. url .. ": " .. M.error_text(rc)
  end
  local reply, rc2 = M.recv_blocking(sock)
  if not reply then
    M.close(sock)
    return nil, "no reply from " .. url .. ": " .. M.error_text(rc2)
  end
  M.close(sock)
  return reply
end

return M
