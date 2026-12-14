package com.innocence.server.common.sync;

import org.springframework.context.annotation.Configuration;
import org.springframework.web.socket.config.annotation.EnableWebSocket;
import org.springframework.web.socket.config.annotation.WebSocketConfigurer;
import org.springframework.web.socket.config.annotation.WebSocketHandlerRegistry;

@Configuration
@EnableWebSocket
public class HomeSocketConfig implements WebSocketConfigurer {
    private final HomeSocket socket;

    public HomeSocketConfig(HomeSocket socket) { this.socket = socket; }

    @Override
    public void registerWebSocketHandlers(WebSocketHandlerRegistry registry) {
        registry.addHandler(socket, "/ws/app").addInterceptors(socket);
    }
}
