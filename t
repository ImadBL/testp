---------------------------
import org.springframework.context.annotation.Bean;
import org.springframework.security.oauth2.client.registration.ClientRegistration;
import org.springframework.security.oauth2.client.registration.ClientRegistrationRepository;
import org.springframework.security.oauth2.client.registration.InMemoryClientRegistrationRepository;
import org.springframework.security.oauth2.core.AuthorizationGrantType;

@Bean
public ClientRegistration gedClientRegistration(
        GedClientProperties gedClientProperties) {

    var oauth = gedClientProperties.getOAuth();

    return ClientRegistration.withRegistrationId("ged")
            .tokenUri(oauth.getTokenUrl())
            .clientId(oauth.getClientId())
            .clientSecret(oauth.getClientSecret())
            .scope(oauth.getScope())
            .authorizationGrantType(AuthorizationGrantType.CLIENT_CREDENTIALS)
            .build();
}

@Bean
public ClientRegistrationRepository gedClientRegistrationRepository(
        ClientRegistration gedClientRegistration) {

    return new InMemoryClientRegistrationRepository(gedClientRegistration);
}

<dependency>
    <groupId>org.springframework.boot</groupId>
    <artifactId>spring-boot-starter-security-oauth2-client</artifactId>
</dependency>
