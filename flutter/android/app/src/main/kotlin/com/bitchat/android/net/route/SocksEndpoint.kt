package com.bitchat.android.net.route

class SocksEndpoint(val port: Int, val username: String? = null, val password: String? = null) {
    init {
        require(port in 1..65535)
        require((username == null) == (password == null))
        if (username != null && password != null) SocksCredentials(username, password).validate()
    }
    override fun toString(): String = "SocksEndpoint(loopback:$port, credentials=[redacted])"
}

class SocksCredentials(val username: String, val password: String) {
    fun validate() {
        require(username.toByteArray(Charsets.UTF_8).size in 1..255) { "Invalid proxy username" }
        require(password.toByteArray(Charsets.UTF_8).size in 1..255) { "Invalid proxy password" }
    }

    override fun toString(): String = "SocksCredentials([redacted])"
}
