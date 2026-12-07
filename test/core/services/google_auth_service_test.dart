import 'package:domora/core/services/google_auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';

class _FakeGoogleSignInAuthorizationClient implements GoogleSignInAuthorizationClient {
  _FakeGoogleSignInAuthorizationClient({
    this.headersToReturn,
    this.errorToThrow,
  });

  Map<String, String>? headersToReturn;
  Object? errorToThrow;

  int callCount = 0;
  List<String>? capturedScopes;
  bool? capturedPromptIfNecessary;

  @override
  Future<Map<String, String>?> authorizationHeaders(
    List<String> scopes, {
    bool promptIfNecessary = false,
  }) async {
    callCount++;
    capturedScopes = List<String>.from(scopes);
    capturedPromptIfNecessary = promptIfNecessary;
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    return headersToReturn;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeGoogleSignInAccount implements GoogleSignInAccount {
  _FakeGoogleSignInAccount({
    required this.email,
    GoogleSignInAuthorizationClient? authorizationClient,
  }) : _authorizationClient = authorizationClient ??
            _FakeGoogleSignInAuthorizationClient(
              headersToReturn: const {'Authorization': 'Bearer test-access-token'},
            );

  @override
  final String email;

  final GoogleSignInAuthorizationClient _authorizationClient;

  @override
  GoogleSignInAuthorizationClient get authorizationClient => _authorizationClient;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeGoogleSignIn implements GoogleSignIn {
  _FakeGoogleSignIn({
    this.accountToReturn,
    this.initializeError,
    this.authenticateError,
    this.lightweightAccountToReturn,
    this.lightweightReturnsNullFuture = false,
    this.lightweightError,
  });

  final GoogleSignInAccount? accountToReturn;
  Object? initializeError;
  Object? authenticateError;
  GoogleSignInAccount? lightweightAccountToReturn;
  bool lightweightReturnsNullFuture;
  Object? lightweightError;

  int initializeCalls = 0;
  int authenticateCalls = 0;
  int lightweightCalls = 0;
  int signOutCalls = 0;
  String? capturedClientId;
  String? capturedServerClientId;

  @override
  Future<void> initialize({
    String? clientId,
    String? serverClientId,
    String? nonce,
    String? hostedDomain,
  }) async {
    initializeCalls++;
    capturedClientId = clientId;
    capturedServerClientId = serverClientId;
    if (initializeError != null) {
      throw initializeError!;
    }
  }

  @override
  Future<GoogleSignInAccount?>? attemptLightweightAuthentication({
    bool reportAllExceptions = false,
  }) {
    lightweightCalls++;
    if (lightweightError != null) {
      throw lightweightError!;
    }
    if (lightweightReturnsNullFuture) {
      return null;
    }
    return Future<GoogleSignInAccount?>.value(lightweightAccountToReturn);
  }

  @override
  Future<GoogleSignInAccount> authenticate({
    List<String> scopeHint = const <String>[],
  }) async {
    authenticateCalls++;
    if (authenticateError != null) {
      throw authenticateError!;
    }
    return accountToReturn!;
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MinimalFakeGoogleSignIn implements GoogleSignIn {
  @override
  Future<void> initialize({
    String? clientId,
    String? serverClientId,
    String? nonce,
    String? hostedDomain,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _WebGoogleAuthService extends GoogleAuthService {
  _WebGoogleAuthService({required super.googleSignIn});

  @override
  bool get usesWebSignInButton => true;
}

void main() {
  group('GoogleAuthService', () {
    test('passes serverClientId and null clientId to initialize on non-web', () async {
      final account = _FakeGoogleSignInAccount(email: 'user@example.com');
      final fakeSignIn = _FakeGoogleSignIn(accountToReturn: account);
      final service = GoogleAuthService(googleSignIn: fakeSignIn);

      final result = await service.signIn();

      expect(result, same(account));
      expect(service.currentUser, same(account));
      expect(service.lastError, isNull);
      expect(fakeSignIn.initializeCalls, 1);
      expect(fakeSignIn.capturedClientId, isNull);
      expect(fakeSignIn.capturedServerClientId, GoogleAuthService.clientId);
      expect(fakeSignIn.authenticateCalls, 1);
    });

    test('leaves lastError null when user cancels sign-in', () async {
      final fakeSignIn = _FakeGoogleSignIn(
        authenticateError: const GoogleSignInException(
          code: GoogleSignInExceptionCode.canceled,
          description: 'User cancelled',
        ),
      );
      final service = GoogleAuthService(googleSignIn: fakeSignIn);

      final result = await service.signIn();

      expect(result, isNull);
      expect(service.lastError, isNull);
      expect(service.currentUser, isNull);
    });

    test('sets lastError and skips authenticate when initialize throws GoogleSignInException', () async {
      final fakeSignIn = _FakeGoogleSignIn(
        initializeError: const GoogleSignInException(
          code: GoogleSignInExceptionCode.clientConfigurationError,
          description: 'serverClientId must be provided on Android',
        ),
      );
      final service = GoogleAuthService(googleSignIn: fakeSignIn);

      final result = await service.signIn();

      expect(result, isNull);
      expect(fakeSignIn.authenticateCalls, 0);
      expect(service.lastError, contains('clientConfigurationError'));
      expect(service.lastError, contains('serverClientId must be provided on Android'));
    });

    test('sets lastError on non-GoogleSignInException and clears it on retry or signOut', () async {
      final account = _FakeGoogleSignInAccount(email: 'user@example.com');
      final fakeSignIn = _FakeGoogleSignIn(
        accountToReturn: account,
        authenticateError: StateError('network unavailable'),
      );
      final service = GoogleAuthService(googleSignIn: fakeSignIn);

      final failedResult = await service.signIn();
      expect(failedResult, isNull);
      expect(service.lastError, contains('network unavailable'));

      // signOut clears lastError
      await service.signOut();
      expect(service.lastError, isNull);
      expect(fakeSignIn.signOutCalls, 1);

      // Subsequent signIn resets lastError and succeeds
      fakeSignIn.authenticateError = null;
      final successResult = await service.signIn();
      expect(successResult, same(account));
      expect(service.lastError, isNull);
    });

    test('initialize() delegates to GoogleSignIn.initialize once', () async {
      final fakeSignIn = _FakeGoogleSignIn();
      final service = GoogleAuthService(googleSignIn: fakeSignIn);

      await service.initialize();
      await service.initialize();

      expect(fakeSignIn.initializeCalls, 1);
      expect(fakeSignIn.capturedServerClientId, GoogleAuthService.clientId);
    });

    test('recordSignedInAccount sets currentUser and clears lastError', () async {
      final account = _FakeGoogleSignInAccount(email: 'web@example.com');
      final fakeSignIn = _FakeGoogleSignIn(
        authenticateError: StateError('prior error'),
      );
      final service = GoogleAuthService(googleSignIn: fakeSignIn);

      await service.signIn();
      expect(service.lastError, isNotNull);

      service.recordSignedInAccount(account);
      expect(service.currentUser, same(account));
      expect(service.lastError, isNull);
    });

    test('signIn() returns null with guidance when usesWebSignInButton is true', () async {
      final fakeSignIn = _FakeGoogleSignIn();
      final service = _WebGoogleAuthService(googleSignIn: fakeSignIn);

      final result = await service.signIn();

      expect(result, isNull);
      expect(service.lastError, 'Use the Google Sign-In button to continue on Web.');
      expect(fakeSignIn.initializeCalls, 0);
      expect(fakeSignIn.authenticateCalls, 0);
    });

    group('getAuthorizationHeaders', () {
      test('returns Bearer authorization headers for signed-in user and forwards scopes', () async {
        final authClient = _FakeGoogleSignInAuthorizationClient(
          headersToReturn: const {
            'Authorization': 'Bearer oauth2-token-123',
            'X-Goog-AuthUser': '0',
          },
        );
        final account = _FakeGoogleSignInAccount(
          email: 'user@example.com',
          authorizationClient: authClient,
        );
        final fakeSignIn = _FakeGoogleSignIn(accountToReturn: account);
        final service = GoogleAuthService(googleSignIn: fakeSignIn);

        await service.signIn();
        final headers = await service.getAuthorizationHeaders(promptIfNecessary: false);

        expect(headers, isNotNull);
        expect(headers!['Authorization'], 'Bearer oauth2-token-123');
        expect(service.lastError, isNull);
        expect(authClient.callCount, 1);
        expect(authClient.capturedScopes, equals(GoogleAuthService.scopes));
        expect(authClient.capturedPromptIfNecessary, isFalse);
        expect(fakeSignIn.lightweightCalls, 0);
      });

      test('restores session via attemptLightweightAuthentication when currentUser is null', () async {
        final authClient = _FakeGoogleSignInAuthorizationClient(
          headersToReturn: const {'Authorization': 'Bearer restored-token'},
        );
        final restoredAccount = _FakeGoogleSignInAccount(
          email: 'restored@example.com',
          authorizationClient: authClient,
        );
        final fakeSignIn = _FakeGoogleSignIn(
          lightweightAccountToReturn: restoredAccount,
        );
        final service = GoogleAuthService(googleSignIn: fakeSignIn);

        final headers = await service.getAuthorizationHeaders();

        expect(headers, equals({'Authorization': 'Bearer restored-token'}));
        expect(service.currentUser, same(restoredAccount));
        expect(service.lastError, isNull);
        expect(fakeSignIn.initializeCalls, 1);
        expect(fakeSignIn.lightweightCalls, 1);
        expect(authClient.capturedPromptIfNecessary, isTrue);
      });

      test('returns null and sets lastError when not signed in and lightweight auth finds no session', () async {
        final fakeSignIn = _FakeGoogleSignIn(lightweightAccountToReturn: null);
        final service = GoogleAuthService(googleSignIn: fakeSignIn);

        final headers = await service.getAuthorizationHeaders();

        expect(headers, isNull);
        expect(
          service.lastError,
          'Not signed in to Google. Please reconnect Google Drive.',
        );
        expect(fakeSignIn.lightweightCalls, 1);
      });

      test('handles fakes without attemptLightweightAuthentication or null Future safely', () async {
        // 1. Fake relying on noSuchMethod for attemptLightweightAuthentication
        final minimalService = GoogleAuthService(googleSignIn: _MinimalFakeGoogleSignIn());
        expect(await minimalService.getAuthorizationHeaders(), isNull);
        expect(
          minimalService.lastError,
          'Not signed in to Google. Please reconnect Google Drive.',
        );

        // 2. Platform returning null Future (e.g., Web FedCM mode)
        final webNullFutureSignIn = _FakeGoogleSignIn(lightweightReturnsNullFuture: true);
        final webService = GoogleAuthService(googleSignIn: webNullFutureSignIn);
        expect(await webService.getAuthorizationHeaders(), isNull);
        expect(
          webService.lastError,
          'Not signed in to Google. Please reconnect Google Drive.',
        );

        // 3. Lightweight restore throwing an error is absorbed cleanly
        final errorLightweightSignIn = _FakeGoogleSignIn(
          lightweightError: StateError('lightweight unavailable'),
        );
        final errorLightweightService = GoogleAuthService(googleSignIn: errorLightweightSignIn);
        expect(await errorLightweightService.getAuthorizationHeaders(), isNull);
        expect(
          errorLightweightService.lastError,
          'Not signed in to Google. Please reconnect Google Drive.',
        );
      });

      test('returns null and sets lastError when Drive permission is denied', () async {
        final authClient = _FakeGoogleSignInAuthorizationClient(headersToReturn: null);
        final account = _FakeGoogleSignInAccount(
          email: 'user@example.com',
          authorizationClient: authClient,
        );
        final fakeSignIn = _FakeGoogleSignIn(accountToReturn: account);
        final service = GoogleAuthService(googleSignIn: fakeSignIn);

        await service.signIn();
        final headers = await service.getAuthorizationHeaders();

        expect(headers, isNull);
        expect(
          service.lastError,
          'Google Drive permission not granted. Please authorize Drive access.',
        );
      });

      test('catches authorization exceptions, records formatted lastError, and returns null', () async {
        final authClient = _FakeGoogleSignInAuthorizationClient(
          errorToThrow: const GoogleSignInException(
            code: GoogleSignInExceptionCode.interrupted,
            description: 'Consent dialog interrupted',
          ),
        );
        final account = _FakeGoogleSignInAccount(
          email: 'user@example.com',
          authorizationClient: authClient,
        );
        final fakeSignIn = _FakeGoogleSignIn(accountToReturn: account);
        final service = GoogleAuthService(googleSignIn: fakeSignIn);

        await service.signIn();
        final headers = await service.getAuthorizationHeaders();

        expect(headers, isNull);
        expect(service.lastError, contains('interrupted'));
        expect(service.lastError, contains('Consent dialog interrupted'));
      });
    });
  });
}
