/// Supabase 클라이언트 설정 (anon/publishable key — RLS 필수)
/// 절제와 만화가 함께 쓰는 프로젝트(kkd개인)입니다. 로그인도 하나입니다.
/// 만화 표는 [schema] 스키마에 있습니다.
class SupabaseConfig {
  static const schema = 'webtoon';

  static const url = 'https://jpnracwqvvitcactnmkk.supabase.co';
  /// coad 프로젝트 anon key (publishableKey 파라미터로 전달)
  static const publishableKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImpwbnJhY3dxdnZpdGNhY3RubWtrIiwicm9sZSI6ImFub24iLCJpYXQiOjE3NDk4NzE4NzUsImV4cCI6MjA2NTQ0Nzg3NX0.OA1Cza0z3TWZnSUSahfV0HPmIYbCb2uWAl3RJRtUPCs';
}
