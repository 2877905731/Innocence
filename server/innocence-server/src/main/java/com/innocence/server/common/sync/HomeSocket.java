package com.innocence.server.common.sync;

import com.innocence.server.common.exception.BusinessException;
import com.innocence.server.modules.account.domain.UserSession;
import com.innocence.server.modules.account.mapper.UserMapper;
import com.innocence.server.modules.account.service.SessionAuthService;
import jakarta.annotation.PreDestroy;
import org.springframework.http.HttpStatus;
import org.springframework.http.server.ServerHttpRequest;
import org.springframework.http.server.ServerHttpResponse;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.event.TransactionalEventListener;
import org.springframework.web.socket.*;
import org.springframework.web.socket.handler.TextWebSocketHandler;
import org.springframework.web.socket.server.HandshakeInterceptor;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicBoolean;

@Component
public class HomeSocket extends TextWebSocketHandler implements HandshakeInterceptor {
    private static final String IDENTITY = HomeSocket.class.getName();
    private static final Set<String> SLOTS = Set.of("desktop", "mobile", "tablet");
    private final SessionAuthService auth;
    private final UserMapper users;
    private final Map<Long, Map<String, Peer>> peers = new ConcurrentHashMap<>();
    private final Set<Peer> dirty = ConcurrentHashMap.newKeySet();
    private final ExecutorService deliveries = Executors.newFixedThreadPool(2, task -> {
        Thread thread = new Thread(task, "home-change-delivery");
        thread.setDaemon(true);
        return thread;
    });

    public HomeSocket(SessionAuthService auth, UserMapper users) {
        this.auth = auth;
        this.users = users;
    }

    private record Identity(Long owner, String slot, byte[] fingerprint) {}

    private static byte[] fingerprint(String token) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(token.getBytes(StandardCharsets.UTF_8));
        } catch (NoSuchAlgorithmException impossible) {
            throw new IllegalStateException(impossible);
        }
    }

    @Override
    public boolean beforeHandshake(ServerHttpRequest request, ServerHttpResponse response,
                                   WebSocketHandler handler, Map<String, Object> attributes) {
        String header = request.getHeaders().getFirst("Authorization");
        if (header != null && header.regionMatches(true, 0, "Bearer ", 0, 7)) {
            try {
                String token = header.substring(7).trim();
                var session = auth.requireActiveSession(request.getHeaders().getFirst("X-Device-Type"), token);
                if (!SLOTS.contains(session.getDeviceSlot())) {
                    response.setStatusCode(HttpStatus.FORBIDDEN);
                    return false;
                }
                attributes.put(IDENTITY, new Identity(session.getUserId(), session.getDeviceSlot(), fingerprint(token)));
                return true;
            } catch (BusinessException ignored) {
                // The handshake never returns or logs the supplied credential.
            }
        }
        response.setStatusCode(HttpStatus.UNAUTHORIZED);
        return false;
    }

    @Override
    public void afterHandshake(ServerHttpRequest request, ServerHttpResponse response,
                               WebSocketHandler handler, Exception exception) {}

    private static final class Peer {
        final WebSocketSession socket;
        final Identity identity;
        final Set<HomeChange.Kind> pending = ConcurrentHashMap.newKeySet();
        final AtomicBoolean sending = new AtomicBoolean();

        Peer(WebSocketSession socket, Identity identity) {
            this.socket = socket;
            this.identity = identity;
        }
    }

    @Override
    public void afterConnectionEstablished(WebSocketSession socket) throws IOException {
        if (!(socket.getAttributes().get(IDENTITY) instanceof Identity identity)) {
            socket.close(CloseStatus.POLICY_VIOLATION);
            return;
        }
        peers.compute(identity.owner(), (owner, group) -> {
            if (group == null) group = new ConcurrentHashMap<>();
            group.put(socket.getId(), new Peer(socket, identity));
            return group;
        });
    }

    @Override
    public void afterConnectionClosed(WebSocketSession socket, CloseStatus status) {
        if (socket.getAttributes().get(IDENTITY) instanceof Identity id) {
            peers.computeIfPresent(id.owner(), (owner, group) -> {
                Peer removed = group.remove(socket.getId());
                if (removed != null) dirty.remove(removed);
                return group.isEmpty() ? null : group;
            });
        }
    }

    @Override
    protected void handleTextMessage(WebSocketSession socket, TextMessage message) throws IOException {
        socket.close(CloseStatus.NOT_ACCEPTABLE);
    }

    @TransactionalEventListener
    public void committed(HomeChange change) {
        var group = peers.get(change.owner());
        if (group == null) return;
        for (Peer peer : group.values()) {
            peer.pending.add(change.kind());
            dirty.add(peer);
        }
    }

    // Never block a committing HTTP request or a scheduler thread on socket I/O.
    @Scheduled(fixedDelay = 250)
    public void flush() {
        for (Peer peer : dirty) {
            if (peer.sending.compareAndSet(false, true)) {
                dirty.remove(peer);
                deliveries.execute(() -> deliver(peer));
            }
        }
    }

    private void deliver(Peer peer) {
        try {
            if (!peer.socket.isOpen() || peer.pending.isEmpty()) return;
            Identity id = peer.identity;
            UserSession current = users.findSessionByUserIdAndSlot(id.owner(), id.slot());
            if (current == null || !Integer.valueOf(1).equals(current.getStatus())
                    || !id.owner().equals(current.getUserId()) || current.getSessionToken() == null
                    || !MessageDigest.isEqual(id.fingerprint(), fingerprint(current.getSessionToken()))) {
                peer.socket.close(CloseStatus.POLICY_VIOLATION);
                return;
            }
            for (HomeChange.Kind kind : HomeChange.Kind.values()) {
                if (!peer.pending.remove(kind)) continue;
                String type = kind.name().toLowerCase(Locale.ROOT);
                peer.socket.sendMessage(new TextMessage(
                        "{\"type\":\"sync.change.notice\",\"bizType\":\"" + type + "\"}"));
            }
        } catch (Exception failure) {
            afterConnectionClosed(peer.socket, CloseStatus.SERVER_ERROR);
            try { peer.socket.close(CloseStatus.SERVER_ERROR); } catch (IOException ignored) {}
        } finally {
            peer.sending.set(false);
        }
    }

    @PreDestroy
    public void shutdown() { deliveries.shutdownNow(); }
}
