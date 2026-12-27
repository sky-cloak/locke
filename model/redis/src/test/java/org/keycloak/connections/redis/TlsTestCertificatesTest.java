/*
 * Copyright 2026 Red Hat, Inc. and/or its affiliates
 * and other contributors as indicated by the @author tags.
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 * http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

package org.keycloak.connections.redis;

import java.io.IOException;
import java.io.InputStream;
import java.io.Reader;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.cert.CertificateException;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.security.interfaces.RSAPrivateKey;
import java.security.interfaces.RSAPublicKey;
import java.util.List;
import java.util.stream.Collectors;

import org.bouncycastle.openssl.PEMKeyPair;
import org.bouncycastle.openssl.PEMParser;
import org.bouncycastle.openssl.jcajce.JcaPEMKeyConverter;
import org.junit.BeforeClass;
import org.junit.ClassRule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

import static org.hamcrest.MatcherAssert.assertThat;
import static org.hamcrest.Matchers.containsInAnyOrder;
import static org.hamcrest.Matchers.is;

public class TlsTestCertificatesTest {

    @ClassRule
    public static final TemporaryFolder DIR = new TemporaryFolder();

    private static TlsTestCertificates files;

    @BeforeClass
    public static void generate() throws Exception {
        files = TlsTestCertificates.generate(DIR.getRoot().toPath());
    }

    @Test
    public void serverCertificateChainsToTheCa() throws Exception {
        X509Certificate ca = readCertificate(files.caCert());
        X509Certificate server = readCertificate(files.serverCert());

        ca.checkValidity();
        server.checkValidity();
        assertThat(ca.getBasicConstraints(), is(0));
        assertThat(server.getIssuerX500Principal(), is(ca.getSubjectX500Principal()));
        server.verify(ca.getPublicKey());
    }

    @Test
    public void serverKeyMatchesTheServerCertificate() throws Exception {
        RSAPublicKey publicKey = (RSAPublicKey) readCertificate(files.serverCert()).getPublicKey();

        try (Reader in = Files.newBufferedReader(files.serverKey(), StandardCharsets.US_ASCII);
             PEMParser parser = new PEMParser(in)) {
            RSAPrivateKey privateKey = (RSAPrivateKey) new JcaPEMKeyConverter()
                    .getKeyPair((PEMKeyPair) parser.readObject()).getPrivate();
            assertThat(privateKey.getModulus(), is(publicKey.getModulus()));
        }
    }

    @Test
    public void serverCertificateNamesTheLocalAddresses() throws Exception {
        List<Object> names = readCertificate(files.serverCert()).getSubjectAlternativeNames().stream()
                .map(name -> name.get(1))
                .collect(Collectors.toList());

        assertThat(names, containsInAnyOrder("localhost", "127.0.0.1", "0.0.0.0"));
    }

    private static X509Certificate readCertificate(Path file) throws IOException, CertificateException {
        try (InputStream in = Files.newInputStream(file)) {
            return (X509Certificate) CertificateFactory.getInstance("X.509").generateCertificate(in);
        }
    }
}
