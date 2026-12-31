/*
 * Copyright 2026 Red Hat, Inc. and/or its affiliates
 * Licensed under the Apache License, Version 2.0 (the "License");
 */

package org.keycloak.keys.redis;

import com.github.benmanes.caffeine.cache.Cache;
import com.github.benmanes.caffeine.cache.Caffeine;
import org.junit.After;
import org.junit.Assert;
import org.junit.Before;
import org.junit.Test;
import org.keycloak.common.util.Time;
import org.keycloak.crypto.KeyWrapper;
import org.keycloak.crypto.PublicKeysWrapper;
import org.keycloak.keys.PublicKeyLoader;

import java.security.KeyPairGenerator;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.function.Predicate;

import static org.hamcrest.MatcherAssert.assertThat;
import static org.hamcrest.Matchers.is;
import static org.hamcrest.Matchers.notNullValue;

/**
 * Confirms the Redis-mode public key store actually resolves and returns a key, i.e. the
 * exact path that returned null / NPE'd under KC_CACHE=redis before docs/adr/0004: an
 * external-IdP / client key is loaded via the {@link PublicKeyLoader}, cached, and served.
 */
public class RedisPublicKeyStorageProviderTest {

    @Before
    public void before() {
        Time.setOffset(0);
    }

    @After
    public void after() {
        Time.setOffset(0);
    }

    @Test
    public void getPublicKey_loadsViaLoaderThenServesFromCache() throws Exception {
        Cache<String, PublicKeysEntry> cache = Caffeine.newBuilder().build();
        RedisPublicKeyStorageProvider provider =
                new RedisPublicKeyStorageProvider(cache, new ConcurrentHashMap<>(), 10, 24 * 60 * 60);

        KeyWrapper kw = new KeyWrapper();
        kw.setKid("kid-1");
        kw.setAlgorithm("RS256");
        kw.setType("RSA");
        kw.setPublicKey(KeyPairGenerator.getInstance("RSA").generateKeyPair().getPublic());

        AtomicInteger loads = new AtomicInteger();
        PublicKeyLoader loader = () -> {
            loads.incrementAndGet();
            return new PublicKeysWrapper(List.of(kw));
        };

        KeyWrapper got = provider.getPublicKey("realm-a:client-x", "kid-1", "RS256", loader);
        assertThat("provider resolved and returned the IdP key (previously null under redis)", got, notNullValue());
        assertThat(got.getKid(), is("kid-1"));
        assertThat("fetched from the IdP exactly once", loads.get(), is(1));

        KeyWrapper cached = provider.getPublicKey("realm-a:client-x", "kid-1", "RS256", loader);
        assertThat(cached, notNullValue());
        assertThat("second lookup served from the per-node cache, no refetch", loads.get(), is(1));
    }

    // The three tests below are those of upstream's InfinispanKeyStorageProviderTest.

    @Test
    public void testExpiredEntryIsNotUsedWhenReloadIsThrottled() {
        // the peer publishes its keys as valid for 5 seconds, less than minTimeBetweenRequests
        ExpiringLoader loader = new ExpiringLoader(5000);
        RedisPublicKeyStorageProvider provider = provider();

        Assert.assertNotNull(provider.getPublicKey("expiring", "kid1", null, loader));
        Assert.assertEquals(1, loader.counter.get());

        // the validity has passed, but the reload is still throttled
        Time.setOffset(6);
        Assert.assertEquals(Collections.emptyList(), provider.getKeys("expiring", loader));
        Assert.assertNull(provider.getPublicKey("expiring", "kid1", null, loader));
        Assert.assertNull(provider.getFirstPublicKey("expiring", kid("kid1"), loader));
        Assert.assertEquals("the reload is throttled, so nothing was fetched", 1, loader.counter.get());
    }

    @Test
    public void testEntryIsExpiredAtTheExactDeadline() {
        ExpiringLoader loader = new ExpiringLoader(5000);
        RedisPublicKeyStorageProvider provider = provider();

        Assert.assertNotNull(provider.getPublicKey("deadline", "kid1", null, loader));

        // the deadline is reached within the same second it was set to, and the reload is still throttled
        Time.setOffset(5);
        Assert.assertEquals(Collections.emptyList(), provider.getKeys("deadline", loader));
        Assert.assertNull(provider.getPublicKey("deadline", "kid1", null, loader));
        Assert.assertNull(provider.getFirstPublicKey("deadline", kid("kid1"), loader));
        Assert.assertEquals(1, loader.counter.get());
    }

    @Test
    public void testEntryExpiredOnArrivalIsNotUsed() {
        // the peer keeps serving a document whose validity has already passed
        ExpiringLoader loader = new ExpiringLoader(-5000);
        RedisPublicKeyStorageProvider provider = provider();

        Assert.assertNull(provider.getPublicKey("expired", "kid1", null, loader));

        Time.setOffset(20);
        Assert.assertNull(provider.getFirstPublicKey("expired", kid("kid1"), loader));

        Time.setOffset(40);
        Assert.assertEquals(Collections.emptyList(), provider.getKeys("expired", loader));

        Assert.assertEquals("every lookup reloaded, none of them was throttled", 3, loader.counter.get());
    }

    private static RedisPublicKeyStorageProvider provider() {
        Cache<String, PublicKeysEntry> cache = Caffeine.newBuilder().build();
        return new RedisPublicKeyStorageProvider(cache, new ConcurrentHashMap<>(), 10, 600);
    }

    private static Predicate<KeyWrapper> kid(String kid) {
        return k -> kid.equals(k.getKid());
    }

    // loader of a single key that the peer publishes as valid until now plus the given amount of milliseconds
    private static class ExpiringLoader implements PublicKeyLoader {

        private final long validityMillis;
        private final AtomicInteger counter = new AtomicInteger(0);

        private ExpiringLoader(long validityMillis) {
            this.validityMillis = validityMillis;
        }

        @Override
        public PublicKeysWrapper loadKeys() {
            counter.incrementAndGet();
            KeyWrapper key = new KeyWrapper();
            key.setKid("kid1");
            key.setAlgorithm("RS256");
            return new PublicKeysWrapper(Collections.singletonList(key), Time.currentTimeMillis() + validityMillis);
        }
    }
}
