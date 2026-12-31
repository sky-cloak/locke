/*
 * Copyright 2026 Red Hat, Inc. and/or its affiliates
 * Licensed under the Apache License, Version 2.0 (the "License");
 */

package org.keycloak.models.cache.redis;

import org.junit.Test;

import static org.hamcrest.MatcherAssert.assertThat;
import static org.hamcrest.Matchers.is;
import static org.hamcrest.Matchers.not;

public class UserCacheKeyTest {

    @Test
    public void federatedIdentityKeysDoNotCollideOnTheDelimiter() {
        assertThat(UserCacheSession.getUserByFederatedIdentityCacheKey("realm", "a.b", "c"),
                is(not(UserCacheSession.getUserByFederatedIdentityCacheKey("realm", "a", "b.c"))));
    }

    @Test
    public void federatedIdentityKeysDoNotCollideOnTheEscapeCharacter() {
        assertThat(UserCacheSession.getUserByFederatedIdentityCacheKey("realm", "a\\", "b.c"),
                is(not(UserCacheSession.getUserByFederatedIdentityCacheKey("realm", "a.b\\", "c"))));
    }
}
