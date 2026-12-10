# HTTP 请求（HttpClient）

> 在游戏脚本中访问外部 HTTP/HTTPS 接口（如第三方 API、自建服务器等）。异步请求，支持 HTTPS。
> 通过全局变量 `http`（或 `GetHttp()`）获取 HttpManager 单例，调用 `Create()` 创建请求。
> **请求 URL 必须命中平台白名单**，否则会被拦截，见文末[注意事项](#注意事项)。

## 基本用法

```lua
http:Create()
    :SetUrl("https://api.example.com/users")
    :OnSuccess(function(client, response)
        local data = cjson.decode(response.dataAsString)
        print("Got " .. #data .. " users")
    end)
    :OnError(function(client, statusCode, error)
        print("Failed: " .. error)
    end)
    :Send()
```

## POST 请求

```lua
http:Create()
    :SetUrl("https://api.example.com/login")
    :SetMethod(HTTP_POST)
    :SetContentType("application/json")
    :SetBody(cjson.encode({ username = "player1", password = "secret" }))
    :OnSuccess(function(client, response)
        local result = cjson.decode(response.dataAsString)
        print("Token: " .. result.token)
    end)
    :Send()
```

## 自定义请求头

```lua
http:Create()
    :SetUrl("https://api.example.com/data")
    :AddHeader("Authorization", "Bearer " .. token)
    :AddHeader("X-Custom", "value")
    :OnSuccess(function(client, response)
        -- response.statusCode, response.dataAsString
    end)
    :Send()
```

## 超时、进度与取消

```lua
local client = http:Create()
    :SetUrl("https://api.example.com/file.bin")
    :SetTimeout(10000) -- 毫秒
    :OnProgress(function(client, downloaded, total)
        print(downloaded .. "/" .. total)
    end)
    :OnSuccess(function(client, response) end)
client:Send()
-- 需要放弃时：client:Cancel()
```

## 回调参数

| 回调 | 参数 |
|------|------|
| OnSuccess | `client: HttpClient, response: HttpResponse` |
| OnError | `client: HttpClient, statusCode: int, error: string` |
| OnProgress | `client: HttpClient, downloaded: int, total: int` |

## HttpResponse 常用字段

| 字段 | 类型 | 说明 |
|------|------|------|
| statusCode | int | HTTP 状态码 |
| success | bool | 2xx 为 true |
| dataAsString | string | 响应体 |
| GetHeader(name) | string | 响应头 |

## HttpMethod 枚举

`HTTP_GET`、`HTTP_POST`、`HTTP_PUT`、`HTTP_DELETE`、`HTTP_PATCH`

## 注意事项

| 事项 | 说明 |
|------|------|
| **白名单** | 客户端和服务端脚本发出的请求都要经过平台 URL 白名单：完整 URL 精确匹配，或域名匹配（仅限 http/https 默认端口，不含子域名）。未命中时 `Send()` 不发请求，直接触发 `OnError`（`statusCode` 为 `0`） |
| **客户端** | 客户端白名单只含平台自身服务，访问第三方或自建接口应放到服务端脚本中发起；客户端还禁用了 `http:CancelAllRequests()` / `GetActiveRequestCount()`，取消请求用 `client:Cancel()` |
| **服务端** | 可访问服务端白名单内的 URL。如需添加白名单，请联系 TapTap 制造团队 |
| **查询参数** | 直接拼在 URL 中：`SetUrl("https://api.example.com/search?q=test&page=1")`；不要用 `AddQuery`，它在白名单沙箱中被忽略 |
