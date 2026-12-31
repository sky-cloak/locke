/*
 * Copyright 2026 Red Hat, Inc. and/or its affiliates
 * Licensed under the Apache License, Version 2.0 (the "License");
 */

package org.keycloak.models.sessions.redis;

import org.junit.Test;
import org.keycloak.models.KeycloakSession;
import org.keycloak.models.UserModel;
import org.keycloak.models.sessions.redis.entities.RedisAuthenticationSessionEntity;
import org.keycloak.models.sessions.redis.entities.RedisRootAuthenticationSessionEntity;
import org.keycloak.sessions.AuthenticationSessionModel;

import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.List;

import static org.hamcrest.MatcherAssert.assertThat;
import static org.hamcrest.Matchers.anEmptyMap;
import static org.hamcrest.Matchers.empty;
import static org.hamcrest.Matchers.is;
import static org.hamcrest.Matchers.nullValue;
import static org.junit.Assert.assertThrows;

/**
 * The user selected in an authentication session cannot be swapped for another one, or cleared,
 * without resetting the authentication, as with the Infinispan provider.
 */
public class RedisAuthenticationSessionUserTest {

    private final RedisAuthenticationSessionEntity entity = new RedisAuthenticationSessionEntity();
    private final List<String> persistedUsers = new ArrayList<>();

    private RedisAuthenticationSessionAdapter adapter() {
        KeycloakSession session = stub(KeycloakSession.class, null);
        RedisRootAuthenticationSessionAdapter root = new RedisRootAuthenticationSessionAdapter(session, null, null,
                new RedisRootAuthenticationSessionEntity("root", "realm", 0), 10) {
            @Override
            void onChildUpdated(String tabId, RedisAuthenticationSessionEntity child) {
                persistedUsers.add(child.getAuthUserId());
            }

            @Override
            void onChildAuthenticated(String userId) {
            }
        };
        return new RedisAuthenticationSessionAdapter(session, root, "tab", entity);
    }

    private static <T> T stub(Class<T> type, String id) {
        return type.cast(Proxy.newProxyInstance(type.getClassLoader(), new Class<?>[] { type },
                (proxy, method, args) -> method.getName().equals("getId") ? id : null));
    }

    @Test
    public void selectedUserCannotChange() {
        RedisAuthenticationSessionAdapter authSession = adapter();
        authSession.setAuthenticatedUser(stub(UserModel.class, "alice"));
        authSession.setAuthenticatedUser(stub(UserModel.class, "alice"));

        assertThrows(IllegalStateException.class, () -> authSession.setAuthenticatedUser(stub(UserModel.class, "bob")));
        assertThrows(IllegalStateException.class, () -> authSession.setAuthenticatedUser(null));
        assertThat(entity.getAuthUserId(), is("alice"));
        assertThat(persistedUsers.get(persistedUsers.size() - 1), is("alice"));
    }

    @Test
    public void resetClearsUserAndProgressButKeepsClientNotes() {
        RedisAuthenticationSessionAdapter authSession = adapter();
        authSession.setAuthenticatedUser(stub(UserModel.class, "alice"));
        authSession.setExecutionStatus("password", AuthenticationSessionModel.ExecutionStatus.SUCCESS);
        authSession.setAuthNote("auth", "value");
        authSession.setUserSessionNote("user", "value");
        authSession.addRequiredAction("UPDATE_PASSWORD");
        authSession.setClientNote("client", "value");

        authSession.resetAuthentication();

        assertThat(entity.getAuthUserId(), is(nullValue()));
        assertThat(persistedUsers.get(persistedUsers.size() - 1), is(nullValue()));
        assertThat(authSession.getExecutionStatus(), is(anEmptyMap()));
        assertThat(entity.getAuthNotes(), is(anEmptyMap()));
        assertThat(authSession.getUserSessionNotes(), is(anEmptyMap()));
        assertThat(authSession.getRequiredActions(), is(empty()));
        assertThat(authSession.getClientNote("client"), is("value"));
        authSession.setAuthenticatedUser(stub(UserModel.class, "bob"));
        assertThat(entity.getAuthUserId(), is("bob"));
    }
}
