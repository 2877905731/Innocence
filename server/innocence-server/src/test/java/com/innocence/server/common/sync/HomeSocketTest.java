package com.innocence.server.common.sync;

import com.innocence.server.modules.account.domain.UserSession;
import com.innocence.server.modules.account.mapper.UserMapper;
import com.innocence.server.modules.account.service.SessionAuthService;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpStatus;
import org.springframework.http.server.ServerHttpRequest;
import org.springframework.http.server.ServerHttpResponse;
import org.springframework.web.socket.CloseStatus;
import org.springframework.web.socket.TextMessage;
import org.springframework.web.socket.WebSocketSession;

import java.util.HashMap;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

class HomeSocketTest {
    private final SessionAuthService auth = mock(SessionAuthService.class);
    private final UserMapper users = mock(UserMapper.class);
    private final HomeSocket channel = new HomeSocket(auth, users);
    private final ServerHttpRequest request = mock(ServerHttpRequest.class);
    private final ServerHttpResponse response = mock(ServerHttpResponse.class);
    private final Map<String, Object> attributes = new HashMap<>();

    @AfterEach void close() { channel.shutdown(); }

    private UserSession fixture(String slot) {
        var current = new UserSession();
        current.setUserId(7L);
        current.setDeviceSlot(slot);
        current.setSessionToken("test-session");
        current.setStatus(1);
        HttpHeaders headers = new HttpHeaders();
        headers.setBearerAuth("test-session");
        headers.set("X-Device-Type", "windows");
        headers.set("X-User-Id", "99");
        when(request.getHeaders()).thenReturn(headers);
        when(auth.requireActiveSession("windows", "test-session")).thenReturn(current);
        when(users.findSessionByUserIdAndSlot(7L, slot)).thenReturn(current);
        return current;
    }

    @Test void missingCredentialsAndAdminSlotsAreRejected() {
        when(request.getHeaders()).thenReturn(new HttpHeaders());
        assertFalse(channel.beforeHandshake(request, response, channel, attributes));
        verify(response).setStatusCode(HttpStatus.UNAUTHORIZED);
        fixture("admin_web");
        assertFalse(channel.beforeHandshake(request, response, channel, attributes));
        verify(response).setStatusCode(HttpStatus.FORBIDDEN);
        assertTrue(attributes.isEmpty());
    }

    private WebSocketSession connect() throws Exception {
        assertTrue(channel.beforeHandshake(request, response, channel, attributes));
        WebSocketSession ws = mock(WebSocketSession.class);
        when(ws.getId()).thenReturn("peer");
        when(ws.getAttributes()).thenReturn(attributes);
        when(ws.isOpen()).thenReturn(true);
        channel.afterConnectionEstablished(ws);
        return ws;
    }

    @Test void onlyTokenOwnerReceivesCoalescedInvalidationWithoutTaskContents() throws Exception {
        fixture("desktop");
        var ws = connect();
        channel.committed(HomeChange.focus(99L));
        channel.committed(HomeChange.plan(7L));
        channel.committed(HomeChange.plan(7L));
        channel.flush();
        verify(ws, timeout(2000).times(1)).sendMessage(argThat(message ->
                message instanceof TextMessage frame && frame.getPayload().equals(
                    "{\"type\":\"sync.change.notice\",\"bizType\":\"plan\"}")));
        channel.afterConnectionClosed(ws, CloseStatus.NORMAL);
        channel.committed(HomeChange.plan(7L));
        channel.flush();
        verify(ws, times(1)).sendMessage(any());
    }

    @Test void aRotatedSessionCannotKeepReceivingEvents() throws Exception {
        UserSession record = fixture("desktop");
        var ws = connect();
        record.setSessionToken("rotated");
        channel.committed(HomeChange.focus(7L));
        channel.flush();
        verify(ws, timeout(2000)).close(CloseStatus.POLICY_VIOLATION);
        verify(ws, never()).sendMessage(any());
    }
}
